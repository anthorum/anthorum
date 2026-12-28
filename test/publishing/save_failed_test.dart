import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/app_mobile.dart';

final class _NoPortal extends FilePickerPlatform {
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
  }) => throw Exception(
    'The name org.freedesktop.portal.Desktop was not provided by any .service '
    'files',
  );
}

void main() {
  testWidgets('a PDF that cannot be saved says so', (tester) async {
    final original = FilePickerPlatform.instance;
    FilePickerPlatform.instance = _NoPortal();
    addTearDown(() => FilePickerPlatform.instance = original);
    // The save dialog is a computer's way out.
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    await tester.pump();
    final dynamic home = tester.state(find.byType(HomeScreen));
    await home.handOutPdfForTesting('Plan', Uint8List(3));
    await tester.pump();
    expect(find.textContaining('Could not save Plan.pdf.'), findsOneWidget);
    expect(find.textContaining('xdg-desktop-portal'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });
}
