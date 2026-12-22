import 'models.dart';
import 'validation.dart' show isSafeVaultPath;

/// The property of a task or a page that keeps its pictures.
const picturesField = 'pictures';

/// The vault paths of a `pictures` property: under `assets/`,
/// comma-separated, once each in the written order. Any other path is left
/// out.
List<String> picturePaths(Object? value) => {
  for (final part in (value is List ? value.join(',') : '${value ?? ''}').split(
    ',',
  ))
    if (part.trim() case final path
        when path.startsWith('assets/') && isSafeVaultPath(path))
      path,
}.toList();

/// The pictures of [task], the first one standing for it.
List<String> taskPictures(TaskRef task) =>
    picturePaths(task.properties[picturesField]);

/// The picture that stands for a page, such as a person's face: the first of
/// its `pictures`, else the first picture on the page.
String? notePicture(NoteRef note) =>
    picturePaths(note.properties[picturesField]).firstOrNull ??
    note.attachments
        .where((a) => a.kind == 'image')
        .map((a) => a.path)
        .firstOrNull;
