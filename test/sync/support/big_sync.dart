import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/sync_review.dart';
import 'package:anthorum/vault.dart';

/// One sync by a person who says yes to a big one.
Future<SyncResult> syncSayingYes(
  Vault vault,
  NextcloudSync Function() sync,
) async {
  try {
    return await sync().sync(vault);
  } on SyncNeedsReview catch (waits) {
    await answerSyncReview(vault.storage, waits.review, SyncReviewAnswer.sync);
    return sync().sync(vault);
  }
}
