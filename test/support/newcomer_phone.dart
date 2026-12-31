// The plugins of the made-up phone (package:button_walk/newcomer_phone.dart):
// its file list answers for file_picker, its share sheet for share_plus.
// ignore_for_file: depend_on_referenced_packages
import 'dart:io';
import 'dart:typed_data';

import 'package:button_walk/newcomer_phone.dart';
import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';

export 'package:button_walk/newcomer_phone.dart';

/// The phone's own file list answers when the app asks for a file, and its
/// share sheet when the app hands one out.
class PhoneFilePicker extends FilePickerPlatform {
  PhoneFilePicker(this.phone, this.folder);
  final NewcomerPhone phone;
  final Directory folder;

  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    final file = await phone.pick(switch (type) {
      FileType.image => const ['jpg', 'png'],
      FileType.audio => const ['m4a', 'mp3'],
      _ => allowedExtensions ?? const [],
    });
    return [if (file != null) _Picked(file.file)];
  }

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    Function(FilePickerStatus)? onFileSaving,
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => await phone.send(fileName)
      ? folder.uri.resolve(Uri.encodeComponent(fileName))
      : null;

  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    String? initialDirectory,
    AndroidOptions androidOptions = const AndroidOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => null;
}

final class _Picked extends PlatformFile {
  _Picked(this.file);
  final File file;
  @override
  String get name => file.uri.pathSegments.last;
  @override
  Uri get uri => file.uri;
  @override
  XFile get xFile => XFile(file.path);
  @override
  int? lengthSync() => file.lengthSync();
  @override
  Future<int> length() => file.length();
  @override
  Future<Uint8List> readAsBytes() => file.readAsBytes();
  @override
  Stream<Uint8List> readAsByteStream() =>
      file.openRead().map(Uint8List.fromList);
}

/// The phone's share sheet, for every file the app gives to another app.
class PhoneShare extends SharePlatform {
  /// The phone of the test that runs now: the app keeps the first [PhoneShare].
  static late NewcomerPhone phone;

  @override
  Future<ShareResult> share(ShareParams params) async =>
      await phone.send(
        params.fileNameOverrides?.first ?? params.files!.first.name,
      )
      ? const ShareResult('phone', ShareResultStatus.success)
      : const ShareResult('', ShareResultStatus.dismissed);
}
