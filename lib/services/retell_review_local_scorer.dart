/// 复述的本地评分（离线、免登录）。
///
/// 云端 `evaluate-review` 需要登录令牌，未登录时整条链路不可用。这里给一个
/// 纯本地的兜底：把本地 ASR 转录和原文做词级对齐，产出与云端 schema 同构的
/// [RetellReviewEvaluation]，UI 报告层无需感知来源差异。
///
/// 能力边界（务必如实告知用户）：
/// - 只有「覆盖度 / 词准确率 / 语速」这类可对齐、可计算的指标
/// - 没有大模型写的语义点评，`summary` 是模板化描述，不是 AI 生成的评价
library;

import '../models/retell_review_evaluation.dart';

/// 对齐操作类型。
enum _Op { equal, replace, missing, extra }

class _AlignResult {
  final List<String> reference;
  final List<String> hypothesis;

  /// 与 [reference] 等长的操作序列。
  final List<_Op> ops;

  const _AlignResult(this.reference, this.hypothesis, this.ops);
}

/// 对一次复述做本地评分。
///
/// [reference] 是原文，[hypothesis] 是本地 ASR 转录，[audioDuration] 用于算语速。
/// [languageCode] 只影响文案语种（zh / 其它走英文）。
RetellReviewEvaluation scoreRetellReviewLocal({
  required String reference,
  required String hypothesis,
  Duration? audioDuration,
  String languageCode = 'zh',
}) {
  final zh = languageCode.toLowerCase().startsWith('zh');
  final refTokens = _tokenize(reference);
  final hypTokens = _tokenize(hypothesis);

  if (refTokens.isEmpty) {
    return RetellReviewEvaluation(
      transcript: hypothesis.trim(),
      summary: zh ? '原文为空，无法评分。' : 'Reference text is empty.',
      rating: RetellReviewRating.poor,
    );
  }

  final align = _align(refTokens, hypTokens);
  final matched = align.ops.where((op) => op == _Op.equal).length;
  final accuracy = matched / refTokens.length;

  final keyPoints = _buildKeyPoints(
    reference: reference,
    align: align,
    zh: zh,
  );
  final coveredCount = keyPoints
      .where((k) => k.status == RetellReviewKeyPointStatus.covered)
      .length;
  final coverage = keyPoints.isEmpty
      ? accuracy
      : keyPoints
                .map(
                  (k) => switch (k.status) {
                    RetellReviewKeyPointStatus.covered => 1.0,
                    RetellReviewKeyPointStatus.partial => 0.5,
                    _ => 0.0,
                  },
                )
                .reduce((a, b) => a + b) /
            keyPoints.length;

  final composite = accuracy * 0.65 + coverage * 0.35;
  final rating = _ratingFor(composite);
  final corrections = _buildCorrections(align, zh: zh);
  final wpm = _wordsPerMinute(hypTokens.length, audioDuration);
  final summary = _summaryText(
    zh: zh,
    accuracy: accuracy,
    covered: coveredCount,
    total: keyPoints.length,
    wpm: wpm,
  );
  final suggestion = _suggestionText(
    zh: zh,
    keyPoints: keyPoints,
    corrections: corrections,
  );

  return RetellReviewEvaluation(
    transcript: hypothesis.trim(),
    summary: summary,
    rating: rating,
    keyPoints: keyPoints,
    suggestion: suggestion,
    corrections: corrections,
  );
}

// ---------------------------------------------------------------------------
// 文本归一化与对齐
// ---------------------------------------------------------------------------

final _punctuation = RegExp(r'''[.,!?;:"“”‘’()\[\]{}<>/\\|`~@#$%^&*_+=—–-]''');
final _spaces = RegExp(r'\s+');

/// 归一化并按空格切词；中文等无空格语言退化为按字切分。
List<String> _tokenize(String text) {
  final cleaned = text.toLowerCase().replaceAll(_punctuation, ' ');
  final normalized = cleaned.replaceAll(_spaces, ' ').trim();
  if (normalized.isEmpty) return const [];
  final bySpace = normalized.split(' ');
  if (bySpace.length == 1 && _looksLikeCjk(bySpace.first)) {
    return bySpace.first.split('');
  }
  return bySpace;
}

bool _looksLikeCjk(String token) =>
    RegExp(r'[\u4e00-\u9fff]').hasMatch(token);

/// 最长公共子序列对齐；超长文本截断到 600 词，保证 DP 规模可控。
_AlignResult _align(List<String> ref, List<String> hyp) {
  const maxTokens = 600;
  final a = ref.length > maxTokens ? ref.sublist(0, maxTokens) : ref;
  final b = hyp.length > _maxHypTokens
      ? hyp.sublist(0, _maxHypTokens)
      : hyp;

  final dp = List.generate(
    a.length + 1,
    (_) => List<int>.filled(b.length + 1, 0),
  );
  for (var i = a.length - 1; i >= 0; i--) {
    for (var j = b.length - 1; j >= 0; j--) {
      dp[i][j] = a[i] == b[j]
          ? dp[i + 1][j + 1] + 1
          : (dp[i + 1][j] >= dp[i][j + 1] ? dp[i + 1][j] : dp[i][j + 1]);
    }
  }

  final ops = <_Op>[];
  var i = 0;
  var j = 0;
  while (i < a.length && j < b.length) {
    if (a[i] == b[j]) {
      ops.add(_Op.equal);
      i++;
      j++;
    } else if (dp[i + 1][j] >= dp[i][j + 1]) {
      ops.add(_Op.missing);
      i++;
    } else {
      ops.add(_Op.extra);
      j++;
    }
  }
  while (i < a.length) {
    ops.add(_Op.missing);
    i++;
  }

  return _AlignResult(a, b, ops);
}

const _maxHypTokens = 900;

// ---------------------------------------------------------------------------
// 要点
// ---------------------------------------------------------------------------

/// 原文切成要点：先按句，句子过短或过多时再按逗号收拢成 6~8 词一条。
List<String> _splitKeyPointTexts(String reference, {int limit = 8}) {
  final sentences = reference
      .split(RegExp(r'(?<=[.!?;])\s+|\n+'))
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();

  final pieces = <String>[];
  for (final sentence in sentences) {
    final tokens = _tokenize(sentence);
    if (tokens.length <= 14) {
      pieces.add(sentence);
      continue;
    }
    // 长句按逗号拆成 6~14 词的小块。
    var buffer = <String>[];
    for (final part in sentence.split(RegExp(r'[,，、]'))) {
      final partTokens = _tokenize(part);
      if (partTokens.isEmpty) continue;
      if (buffer.length + partTokens.length > 14 && buffer.isNotEmpty) {
        pieces.add(buffer.join(', '));
        buffer = [];
      }
      buffer.addAll(part.trim().split(' '));
    }
    if (buffer.isNotEmpty) pieces.add(buffer.join(' '));
  }

  if (pieces.isEmpty) return [reference.trim()];
  return pieces.take(limit).toList();
}

List<RetellReviewKeyPoint> _buildKeyPoints({
  required String reference,
  required _AlignResult align,
  required bool zh,
}) {
  final texts = _splitKeyPointTexts(reference);
  final points = <RetellReviewKeyPoint>[];
  var cursor = 0;
  for (final text in texts) {
    final tokens = _tokenize(text);
    if (tokens.isEmpty) continue;
    // 用原文词序在参考序列里向前推进，避免同一片段被重复计入。
    var matched = 0;
    var probe = cursor;
    for (final token in tokens) {
      final index = align.reference.indexOf(token, probe);
      if (index < 0) continue;
      if (align.ops[index] == _Op.equal) matched++;
      probe = index + 1;
    }
    cursor = probe;

    final ratio = matched / tokens.length;
    final status = ratio >= 0.8
        ? RetellReviewKeyPointStatus.covered
        : ratio >= 0.4
        ? RetellReviewKeyPointStatus.partial
        : RetellReviewKeyPointStatus.missed;
    points.add(
      RetellReviewKeyPoint(
        keyPoint: text,
        original: text,
        transcript: '',
        status: status,
        feedback: switch (status) {
          RetellReviewKeyPointStatus.covered => zh ? '表达完整' : 'Covered',
          RetellReviewKeyPointStatus.partial => zh ? '部分表达，可再补充' : 'Partly covered',
          _ => zh ? '这条没说到' : 'Missing',
        },
      ),
    );
  }
  return points;
}

// ---------------------------------------------------------------------------
// 纠错
// ---------------------------------------------------------------------------

/// 把对齐结果里的「缺词 — 多词」相邻片段配成一条纠错。
List<RetellReviewCorrection> _buildCorrections(
  _AlignResult align, {
  required bool zh,
  int limit = 6,
}) {
  final corrections = <RetellReviewCorrection>[];
  final ref = align.reference;
  final hyp = align.hypothesis;

  var refIndex = 0;
  var hypIndex = 0;
  var pendingRef = -1;
  var pendingHyp = -1;

  void flush() {
    if (pendingRef < 0 || pendingHyp < 0) return;
    if (corrections.length >= limit) return;
    corrections.add(
      RetellReviewCorrection(
        type: _correctionType(ref[pendingRef]),
        transcript: hyp.sublist(pendingHyp, hypIndex).join(' '),
        correction: ref.sublist(pendingRef, refIndex).join(' '),
        explanation: zh ? '这里应该用原文的说法' : 'Use the original wording here',
      ),
    );
  }

  for (final op in align.ops) {
    switch (op) {
      case _Op.missing:
        if (pendingRef < 0) pendingRef = refIndex;
        refIndex++;
      case _Op.extra:
        if (pendingHyp < 0) pendingHyp = hypIndex;
        hypIndex++;
      case _Op.equal:
        flush();
        pendingRef = -1;
        pendingHyp = -1;
        refIndex++;
        hypIndex++;
      case _Op.replace:
        break;
    }
  }
  flush();

  return corrections;
}

RetellReviewCorrectionType _correctionType(String refWord) {
  const functionWords = {
    'a', 'an', 'the', 'is', 'are', 'was', 'were', 'be', 'been', 'am',
    'to', 'of', 'in', 'on', 'at', 'for', 'with', 'that', 'which', 'who',
    'has', 'have', 'had', 'do', 'does', 'did', 'will', 'would', 'can',
    'could', 'should', 'and', 'but', 'or', 'so', 'because', 'if', 'when',
  };
  return functionWords.contains(refWord)
      ? RetellReviewCorrectionType.grammar
      : RetellReviewCorrectionType.wordChoice;
}

// ---------------------------------------------------------------------------
// 文案
// ---------------------------------------------------------------------------

RetellReviewRating _ratingFor(double composite) {
  if (composite >= 0.92) return RetellReviewRating.perfect;
  if (composite >= 0.8) return RetellReviewRating.excellent;
  if (composite >= 0.65) return RetellReviewRating.good;
  if (composite >= 0.45) return RetellReviewRating.fair;
  return RetellReviewRating.poor;
}

double? _wordsPerMinute(int words, Duration? duration) {
  if (duration == null || duration.inMilliseconds <= 0 || words == 0) {
    return null;
  }
  final minutes = duration.inMilliseconds / 60000.0;
  return words / minutes;
}

String _summaryText({
  required bool zh,
  required double accuracy,
  required int covered,
  required int total,
  required double? wpm,
}) {
  final percent = (accuracy * 100).round();
  final speed = wpm == null ? '' : zh ? '，语速约 ${wpm.round()} 词/分' : ', about ${wpm.round()} wpm';
  if (zh) {
    return '本地评分（离线）：词准确率 $percent%，要点覆盖 $covered/$total$speed。'
        '不含 AI 语义点评，只看词汇对齐与要点完整度。';
  }
  return 'Local (offline) score: $percent% word accuracy, '
      '$covered/$total key points covered$speed. '
      'No AI commentary — alignment and coverage only.';
}

String _suggestionText({
  required bool zh,
  required List<RetellReviewKeyPoint> keyPoints,
  required List<RetellReviewCorrection> corrections,
}) {
  final missed = keyPoints
      .where((k) => k.status == RetellReviewKeyPointStatus.missed)
      .toList();
  if (missed.isNotEmpty) {
    final target = missed.first.keyPoint;
    return zh ? '优先补上这条没提到的内容：$target' : 'Add this missing point: $target';
  }
  if (corrections.isNotEmpty) {
    final first = corrections.first;
    return zh
        ? '把「${first.transcript}」改成「${first.correction}」，再复述一次。'
        : 'Say "${first.correction}" instead of "${first.transcript}".';
  }
  final partial = keyPoints
      .where((k) => k.status == RetellReviewKeyPointStatus.partial)
      .firstOrNull;
  if (partial != null) {
    return zh ? '这条还可以更完整：${partial.keyPoint}' : 'Expand on: ${partial.keyPoint}';
  }
  return zh ? '整体表达到位，保持当前节奏复述下一段。' : 'Solid retell — keep the same pace.';
}
