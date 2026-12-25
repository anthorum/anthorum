import 'package:anthorum/database/revision_publisher.dart';

/// What a sync does with the outbox: writes the files, then marks them sent.
extension PublishRevisions on RevisionPublisher {
  Future<int> publish({required RevisionFileUpload upload}) async {
    final ids = await materialize(write: upload);
    await acknowledge(ids);
    return ids.length;
  }
}
