import 'package:echo_loop/models/retell_review_evaluation.dart';
import 'package:echo_loop/services/retell_review_local_scorer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const reference =
      'Last summer I went to a small town by the sea. '
      'The weather was sunny and the food was cheap. '
      'I stayed there for three days and took many photos.';

  test('完全一致的复述应拿到高分且要点全覆盖', () {
    final result = scoreRetellReviewLocal(
      reference: reference,
      hypothesis: reference,
      audioDuration: const Duration(seconds: 20),
    );

    expect(result.rating, RetellReviewRating.perfect);
    expect(result.corrections, isEmpty);
    expect(
      result.keyPoints.every(
        (k) => k.status == RetellReviewKeyPointStatus.covered,
      ),
      isTrue,
    );
    expect(result.summary, contains('100'));
  });

  test('漏掉一整句时该要点判为 missed，并给出针对性建议', () {
    const hypothesis =
        'Last summer I went to a small town by the sea. '
        'I stayed there for three days and took many photos.';

    final result = scoreRetellReviewLocal(
      reference: reference,
      hypothesis: hypothesis,
      audioDuration: const Duration(seconds: 15),
    );

    final statuses = result.keyPoints.map((k) => k.status).toList();
    expect(statuses, contains(RetellReviewKeyPointStatus.missed));
    expect(result.rating, isNot(RetellReviewRating.perfect));
    expect(result.suggestion, contains('优先补上'));
  });

  test('用错词会产生 wordChoice 纠错', () {
    const hypothesis =
        'Last summer I went to a small town by the sea. '
        'The weather was sunny and the food was expensive. '
        'I stayed there for three days and took many photos.';

    final result = scoreRetellReviewLocal(
      reference: reference,
      hypothesis: hypothesis,
      audioDuration: const Duration(seconds: 18),
    );

    expect(result.corrections, isNotEmpty);
    expect(
      result.corrections.first.type,
      RetellReviewCorrectionType.wordChoice,
    );
    expect(result.corrections.first.transcript, contains('expensive'));
    expect(result.corrections.first.correction, contains('cheap'));
  });

  test('全静音般的空转录不会崩，评级为 poor', () {
    final result = scoreRetellReviewLocal(
      reference: reference,
      hypothesis: '',
      audioDuration: const Duration(seconds: 3),
    );

    expect(result.rating, RetellReviewRating.poor);
    expect(result.transcript, isEmpty);
  });
}
