import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';

/// How a person starts on this device: with an empty journal, with a look at
/// the sample vault first, with the notes they already have, or with an
/// invitation someone sent.
enum StartWay { fresh, sample, device, code, nextcloud, folder, invitation }

/// What the start page returns. [folder] is a computer's own place for the
/// Anthorum folder (docs/app-folders.md), null for Documents › Anthorum.
typedef StartChoice = ({StartWay way, String? folder});

/// The first thing a new person sees, on every device: one button that opens
/// today's page, one that shows a sample first, and one for people who already
/// have notes. It asks nothing
/// about vaults, folders or extensions; those wait in Settings.
class StartPage extends StatefulWidget {
  const StartPage({
    super.key,
    this.onChangeFolder,
    this.canOpenFolder = true,
    this.canOpenInvitation = false,
  });

  /// Picks another place for the Anthorum folder; null hides that line
  /// (phones keep the notes in the app).
  final Future<String?> Function()? onChangeFolder;

  /// Whether notes can be opened from a folder on this device.
  final bool canOpenFolder;

  /// Whether the caller can open an invitation ([StartWay.invitation]).
  final bool canOpenInvitation;

  @override
  State<StartPage> createState() => _StartPageState();
}

class _StartPageState extends State<StartPage> {
  String? _folder;

  void _start(StartWay way) =>
      Navigator.pop<StartChoice>(context, (way: way, folder: _folder));

  Future<void> _existing() async {
    final way = await showAppSheet<StartWay>(
      context,
      isScrollControlled: true,
      builder: (_) => StartExistingSheet(
        canOpenFolder: widget.canOpenFolder,
        canOpenInvitation: widget.canOpenInvitation,
      ),
    );
    if (way != null && mounted) _start(way);
  }

  Future<void> _changeFolder() async {
    final folder = await widget.onChangeFolder!();
    if (folder != null && mounted) setState(() => _folder = folder);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return _StartFrame(
      picture: const AnthorumMark(),
      title: 'Anthorum',
      text: 'Your days, pages and tasks in one place. No account needed.',
      actions: [
        FilledButton(
          key: const ValueKey('start-fresh'),
          onPressed: () => _start(StartWay.fresh),
          child: const Text('Start writing'),
        ),
        TextButton(
          key: const ValueKey('start-sample'),
          onPressed: () => _start(StartWay.sample),
          child: const Text('Show me how it works'),
        ),
        TextButton(
          key: const ValueKey('start-existing'),
          onPressed: _existing,
          child: Text(
            widget.canOpenInvitation
                ? 'I have pages or an invitation'
                : 'I already use Anthorum',
          ),
        ),
      ],
      footer: widget.onChangeFolder == null
          ? Text(
              'Your pages stay on this device.',
              textAlign: TextAlign.center,
              style: quiet,
            )
          : Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(
                  child: Text(
                    'Saved in ${_folder ?? 'Documents › Anthorum'}',
                    style: quiet,
                  ),
                ),
                TextButton(
                  key: const ValueKey('start-folder'),
                  onPressed: _changeFolder,
                  child: const Text('Change'),
                ),
              ],
            ),
    );
  }
}

// Frame: start_existing_sheet
/// Where the notes of someone who already uses Anthorum come from, or what
/// someone sent them.
class StartExistingSheet extends StatelessWidget {
  const StartExistingSheet({
    super.key,
    this.canOpenFolder = true,
    this.canOpenInvitation = false,
  });

  final bool canOpenFolder;
  final bool canOpenInvitation;

  @override
  Widget build(BuildContext context) => AppSheet(
    title: 'Where are your pages?',
    children: [
      for (final (way, icon, title, subtitle) in [
        // Surface: firstStart
        (
          StartWay.device,
          Icons.devices_outlined,
          'On my other device',
          'Connect the two with a code',
        ),
        // Surface: firstStart
        (
          StartWay.code,
          Icons.qr_code_scanner,
          'In a box someone shares with me',
          'Scan the code on their device',
        ),
        // Surface: firstStart
        (
          StartWay.nextcloud,
          Icons.cloud_outlined,
          'In Nextcloud',
          'Sign in and download them',
        ),
        if (canOpenFolder)
          // Surface: firstStart
          (
            StartWay.folder,
            AppIcons.folderOpen,
            'In a folder on this device',
            'For example a copy or a backup',
          ),
        if (canOpenInvitation)
          // Surface: firstStart
          (
            StartWay.invitation,
            Icons.mail_outline,
            'I have an invitation',
            'Open the file someone sent you',
          ),
      ])
        ListTile(
          key: ValueKey('start-${way.name}'),
          leading: Icon(icon),
          title: Text(title),
          subtitle: Text(subtitle),
          onTap: () => Navigator.pop(context, way),
        ),
    ],
  );
}

/// The one question of a test version: may it send error reports. Both
/// answers are equally easy to give and nothing is chosen beforehand.
class ErrorReportsPage extends StatelessWidget {
  const ErrorReportsPage({super.key});

  @override
  Widget build(BuildContext context) => _StartFrame(
    picture: Icon(
      Icons.bug_report_outlined,
      size: kIconLarge,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    ),
    title: 'Help us fix problems',
    text:
        'This test version sends crashes, freezes, errors, how fast it runs '
        'and syncs, the screens and buttons you used, app version, device '
        'model, system, memory, free space, box size in numbers and a random '
        'tester code. It never sends your pages, what you type or file names. '
        'You can switch it off in Settings.',
    actions: [
      for (final (agreed, label) in const [(true, 'Agree'), (false, 'Not now')])
        FilledButton.tonal(
          key: ValueKey('error-reports-$agreed'),
          onPressed: () => Navigator.pop(context, agreed),
          child: Text(label),
        ),
    ],
  );
}

/// Shows the start page over the whole window; null only when the app goes
/// away meanwhile.
Future<StartChoice?> askStart(
  BuildContext context, {
  Future<String?> Function()? onChangeFolder,
  bool canOpenFolder = true,
  bool canOpenInvitation = false,
}) => _ask<StartChoice>(
  context,
  StartPage(
    onChangeFolder: onChangeFolder,
    canOpenFolder: canOpenFolder,
    canOpenInvitation: canOpenInvitation,
  ),
);

/// Asks a tester whether this version may send error reports.
Future<bool> askErrorReports(BuildContext context) async =>
    await _ask<bool>(context, const ErrorReportsPage()) ?? false;

// No transition: the page is the first frame a person sees, not a step on top
// of the empty app behind it.
Future<T?> _ask<T>(BuildContext context, Widget page) =>
    Navigator.of(context, rootNavigator: true).push<T>(
      // Surface: firstStart
      PageRouteBuilder<T>(
        pageBuilder: (_, _, _) => page,
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
      ),
    );

// Frame: start_page, start_page_desktop, start_error_reports
/// Picture, title and one sentence in the middle, the choices at the bottom
/// within reach of a thumb; on a large window all of it sits together.
class _StartFrame extends StatelessWidget {
  const _StartFrame({
    required this.picture,
    required this.title,
    required this.text,
    required this.actions,
    this.footer,
  });

  final Widget picture;
  final String title;
  final String text;
  final List<Widget> actions;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final wide = MediaQuery.sizeOf(context).width >= kSidePeekMinWidth;
    final intro = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ExcludeSemantics(child: picture),
        const SizedBox(height: kSpace24),
        Semantics(
          header: true,
          child: Text(
            title,
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineMedium,
          ),
        ),
        const SizedBox(height: kSpace8),
        Text(
          text,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyLarge?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
    final choices = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: kSpace8,
      children: [...actions, ?footer],
    );
    return PopScope(
      // Nothing is behind this page yet: Back leaves the app, as on any first
      // screen.
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) unawaited(SystemNavigator.pop());
      },
      child: Scaffold(
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: kSidePeekWidth),
              child: CustomScrollView(
                shrinkWrap: wide,
                slivers: [
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Padding(
                      padding: const EdgeInsets.all(kSpace24),
                      child: wide
                          ? Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                intro,
                                const SizedBox(height: kSpace24),
                                choices,
                              ],
                            )
                          : Column(
                              children: [
                                Expanded(child: Center(child: intro)),
                                const SizedBox(height: kSpace24),
                                choices,
                              ],
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The app icon (Three muses) drawn from the theme's colours, the same shapes
/// as the "App icon" node in design/figcraft/specs/alternatives.
class AnthorumMark extends StatelessWidget {
  const AnthorumMark({super.key, this.size = 96});

  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return CustomPaint(
      size: Size.square(size),
      painter: _MarkPainter(
        tile: scheme.primary,
        line: scheme.onPrimary,
        head: scheme.inversePrimary,
      ),
    );
  }
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter({
    required this.tile,
    required this.line,
    required this.head,
  });

  final Color tile;
  final Color line;
  final Color head;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 100);
    canvas.drawRRect(
      RRect.fromLTRBR(0, 0, 100, 100, const Radius.circular(22.5)),
      Paint()..color = tile,
    );
    final stroke = Paint()
      ..color = line
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10
      ..strokeCap = StrokeCap.round;
    final fill = Paint()..color = line;
    for (final (path, end) in [
      (
        Path()
          ..moveTo(44.65, 44.05)
          ..cubicTo(35.28, 33.65, 39.31, 18.78, 50, 16),
        const Offset(50, 16),
      ),
      (
        Path()
          ..moveTo(57.83, 48.34)
          ..cubicTo(71.52, 45.43, 82.38, 56.35, 79.44, 67),
        const Offset(79.44, 67),
      ),
      (
        Path()
          ..moveTo(47.53, 57.61)
          ..cubicTo(43.20, 70.92, 28.31, 74.87, 20.56, 67),
        const Offset(20.56, 67),
      ),
    ]) {
      canvas.drawPath(path, stroke);
      canvas.drawCircle(end, 7.5, fill);
    }
    const centre = Offset(50, 50);
    canvas.drawCircle(centre, 13.5, Paint()..color = head);
    canvas.drawCircle(
      centre,
      13.5,
      Paint()
        ..color = tile
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.5,
    );
  }

  @override
  bool shouldRepaint(_MarkPainter old) =>
      old.tile != tile || old.line != line || old.head != head;
}
