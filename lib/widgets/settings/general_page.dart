import 'dart:async';
import 'package:material_ui/material_ui.dart';
import '../../login_start.dart';
import '../constants.dart';
import '../settings_sheet.dart';
import 'scope_note.dart';
import 'settings_page.dart';

class GeneralPage extends StatefulWidget {
  const GeneralPage({
    super.key,
    required this.settings,
    this.onPaperChanged,
    this.onThemeChanged,
    this.loginStart,
  });
  final SettingsSheet settings;
  final ValueChanged<String>? onPaperChanged;
  final ValueChanged<ThemeMode>? onThemeChanged;

  /// Start at login (desktops); null uses [LoginStart.forPlatform].
  final LoginStart? loginStart;
  @override
  State<GeneralPage> createState() => _GeneralPageState();
}

class _GeneralPageState extends State<GeneralPage> {
  String? selectedPaper;
  late final LoginStart? _loginStart =
      widget.loginStart ?? LoginStart.forPlatform();
  bool _startAtLogin = false;
  bool _loginBusy = false;

  @override
  void initState() {
    super.initState();
    final loginStart = _loginStart;
    if (loginStart != null) {
      unawaited(
        loginStart.isEnabled().then((on) {
          if (mounted) setState(() => _startAtLogin = on);
        }),
      );
    }
  }

  Future<void> _setStartAtLogin(bool on) async {
    setState(() => _loginBusy = true);
    try {
      await _loginStart!.setEnabled(on);
      if (mounted) setState(() => _startAtLogin = on);
    } on Object catch (error) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(SnackBar(content: Text('Start at login: $error')));
      }
    } finally {
      if (mounted) setState(() => _loginBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) => SettingsPage(
    title: 'General',
    children: [
      Padding(
        padding: const EdgeInsets.all(kSpace8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.brightness_6_outlined,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: kSpace12),
                const Text('Appearance'),
              ],
            ),
            const ScopeNote('This device'),
            const SizedBox(height: kSpace8),
            Row(
              children: [
                for (final (mode, label) in const [
                  (ThemeMode.system, 'Auto'),
                  (ThemeMode.light, 'Light'),
                  (ThemeMode.dark, 'Dark'),
                ])
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(right: kSpace8),
                      child: ChoiceChip(
                        showCheckmark: false,
                        label: SizedBox(
                          width: double.infinity,
                          child: Text(label, textAlign: TextAlign.center),
                        ),
                        selected: widget.settings.themeMode == mode,
                        onSelected: (_) {
                          widget.settings.onThemeModeChanged(mode);
                          widget.onThemeChanged?.call(mode);
                        },
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
      ListTile(
        leading: const Icon(Icons.picture_as_pdf_outlined),
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [Text('PDF page size'), ScopeNote('This device')],
        ),
        trailing: DropdownButton<String>(
          value: selectedPaper ?? widget.settings.pdfPaper,
          items: const [
            DropdownMenuItem(value: 'a4', child: Text('A4')),
            DropdownMenuItem(value: 'us-letter', child: Text('Letter')),
            DropdownMenuItem(value: 'a5', child: Text('A5')),
            DropdownMenuItem(value: 'us-legal', child: Text('Legal')),
          ],
          onChanged: (paper) {
            if (paper == null) return;
            setState(() => selectedPaper = paper);
            widget.settings.onPdfPaperChanged?.call(paper);
            widget.onPaperChanged?.call(paper);
          },
        ),
      ),
      // Desktops only: start hidden in the tray / menu bar at login, so
      // sync and AI processing run without opening TyLog.
      if (_loginStart != null)
        ListTile(
          key: const ValueKey('general-start-at-login'),
          leading: const Icon(Icons.power_settings_new_outlined),
          title: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Start at login'),
              ScopeNote('This device · opens in the tray'),
            ],
          ),
          trailing: Switch(
            value: _startAtLogin,
            onChanged: _loginBusy
                ? null
                : (on) => unawaited(_setStartAtLogin(on)),
          ),
          onTap: _loginBusy
              ? null
              : () => unawaited(_setStartAtLogin(!_startAtLogin)),
        ),
      ListTile(
        leading: const Icon(Icons.notifications_outlined),
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [Text('Task reminders'), ScopeNote('This device')],
        ),
        onTap: () => unawaited(widget.settings.onEnableReminders()),
      ),
    ],
  );
}
