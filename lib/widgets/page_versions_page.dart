// Surface: pageVersions
import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum_ui/ds/app_empty_state.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/load_view.dart';
import 'package:anthorum_ui/ds/property_pill.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../nextcloud_sync/conflict_merge.dart';
import '../page_versions.dart';

/// What came back: the whole [version], or [lines] lines of it. [body] is the
/// text the page gets.
typedef PageVersionChoice = ({PageVersion version, String body, int? lines});

/// From this window width the list and the version stand side by side.
const _sideBySide = 840.0;
const _listWidth = 360.0;

String _day(DateTime at) {
  final day = at.toLocal();
  return isoDay(day) == isoDay(DateTime.now())
      ? 'Today'
      : compactHumanDate(day);
}

String _time(DateTime at) => DateFormat('HH:mm').format(at.toLocal());

String _lines(int count) => count == 1 ? '1 line' : '$count lines';

String _changeLabel(PageVersion version) {
  if (version.before == null) return 'First version';
  final (:added, :removed) = versionChange(version);
  final change = switch ((added, removed)) {
    (0, 0) => 'Only empty lines changed',
    (_, 0) => '${_lines(added)} added',
    (0, _) => '${_lines(removed)} removed',
    _ => '${_lines(added)} added, $removed removed',
  };
  return version.split ? '$change, in a second copy of the page' : change;
}

// Frame: page_versions, page_versions_desktop
/// The earlier versions of one page, by day. A tap compares one with the page
/// now. Pops the [PageVersionChoice] the person made; writing it is the
/// caller's.
class PageVersionsPage extends StatefulWidget {
  const PageVersionsPage({
    super.key,
    required this.title,
    required this.now,
    required this.load,
    required this.reader,
  });

  final String title;

  /// The text of the page as it is, without its header.
  final String now;
  final Future<List<PageVersion>> Function() load;

  /// Draws a text as a page to read.
  final Widget Function(String body) reader;

  @override
  State<PageVersionsPage> createState() => _PageVersionsPageState();
}

class _PageVersionsPageState extends State<PageVersionsPage> {
  PageVersion? _picked;
  final _changes = <PageVersion, String>{};

  bool _isNow(PageVersion version) => version.body == widget.now;

  Future<void> _open(PageVersion version, {required bool wide}) async {
    if (wide) {
      setState(() => _picked = version);
      return;
    }
    final choice = await Navigator.of(context).push<PageVersionChoice>(
      MaterialPageRoute(
        builder: (_) => PageVersionPage(
          title: widget.title,
          version: version,
          now: widget.now,
          reader: widget.reader,
        ),
      ),
    );
    if (choice != null && mounted) Navigator.pop(context, choice);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: _TwoLines('Older versions', widget.title)),
    body: SafeArea(
      child: LoadView<List<PageVersion>>(
        load: widget.load,
        doing: 'read the older versions',
        builder: (context, versions) =>
            versions.where((version) => !_isNow(version)).isEmpty
            ? const AppEmptyState(
                icon: Icons.history,
                title: 'No older versions yet',
                hint: 'Anthorum keeps one each time you change this page.',
              )
            : LayoutBuilder(
                builder: (context, box) => box.maxWidth < _sideBySide
                    ? _list(versions, wide: false)
                    : _panes(versions),
              ),
      ),
    ),
  );

  Widget _panes(List<PageVersion> versions) {
    final picked =
        _picked ?? versions.firstWhere((version) => !_isNow(version));
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: _listWidth,
          child: _list(versions, wide: true, picked: picked),
        ),
        const VerticalDivider(width: 1),
        Expanded(
          child: _VersionView(
            key: ObjectKey(picked),
            version: picked,
            now: widget.now,
            reader: widget.reader,
            bar: true,
            onChosen: (choice) => Navigator.pop(context, choice),
          ),
        ),
      ],
    );
  }

  Widget _list(
    List<PageVersion> versions, {
    required bool wide,
    PageVersion? picked,
  }) {
    final theme = Theme.of(context);
    // The branch that went on is the page; a split copy is never "now".
    final now = versions.where((v) => !v.split && _isNow(v)).firstOrNull;
    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: kSpace8),
      itemCount: versions.length,
      itemBuilder: (context, index) {
        final version = versions[index];
        final day = _day(version.at);
        final tile = ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: kSpace8),
          selected: identical(version, picked),
          selectedColor: theme.colorScheme.onSecondaryContainer,
          selectedTileColor: theme.colorScheme.secondaryContainer,
          shape: const RoundedRectangleBorder(borderRadius: kRadiusListTile),
          title: Text(_time(version.at)),
          subtitle: Text(_changes[version] ??= _changeLabel(version)),
          trailing: identical(version, now) ? const PropertyPill('Now') : null,
          onTap: () => _open(version, wide: wide),
        );
        if (index > 0 && _day(versions[index - 1].at) == day) return tile;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                kSpace8,
                kSpace16,
                kSpace8,
                kSpace4,
              ),
              child: Semantics(
                header: true,
                child: Text(
                  day,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
            tile,
          ],
        );
      },
    );
  }
}

/// One older version on a phone: what changed since, or the whole page.
class PageVersionPage extends StatelessWidget {
  const PageVersionPage({
    super.key,
    required this.title,
    required this.version,
    required this.now,
    required this.reader,
  });

  final String title;
  final PageVersion version;
  final String now;
  final Widget Function(String body) reader;

  @override
  Widget build(BuildContext context) => _VersionView(
    title: title,
    version: version,
    now: now,
    reader: reader,
    onChosen: (choice) => Navigator.pop(context, choice),
  );
}

class _TwoLines extends StatelessWidget {
  const _TwoLines(this.title, this.under);

  final String title;
  final String under;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        Text(
          under,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

// Frame: page_version, page_version_lines, page_version_whole
// Frame: page_version_restored, page_version_words
class _VersionView extends StatefulWidget {
  const _VersionView({
    super.key,
    this.title = '',
    required this.version,
    required this.now,
    required this.reader,
    required this.onChosen,
    this.bar = false,
  });

  final String title;
  final PageVersion version;
  final String now;
  final Widget Function(String body) reader;
  final ValueChanged<PageVersionChoice> onChosen;

  /// Beside the list: a bar of its own in place of a page with an app bar.
  final bool bar;

  @override
  State<_VersionView> createState() => _VersionViewState();
}

class _VersionViewState extends State<_VersionView> {
  late final List<ConflictBlock> _blocks = conflictBlocks(
    widget.now,
    widget.version.body,
  );
  late final _words = changedWordsOf(_blocks, _shown);
  late final _moved = movedBlocks(_blocks);
  final _ticked = <int>{};
  final _opened = <int>{};
  bool _whole = false;

  bool get _same => widget.version.body == widget.now;

  int get _tickedLines =>
      _ticked.fold(0, (sum, index) => sum + _blocks[index].lineCount);

  /// Ticks count only where they are seen.
  bool get _onlyLines => !_whole && _ticked.isNotEmpty;

  void _choose() => widget.onChosen((
    version: widget.version,
    body: _onlyLines ? bringBackBlocks(_blocks, _ticked) : widget.version.body,
    lines: _onlyLines ? _tickedLines : null,
  ));

  Widget _toggle() => IconButton(
    tooltip: _whole ? 'Show what changed' : 'Show the whole page',
    icon: Icon(_whole ? Icons.difference_outlined : Icons.article_outlined),
    onPressed: () => setState(() => _whole = !_whole),
  );

  Widget _button() => FilledButton.icon(
    onPressed: _same ? null : _choose,
    icon: const Icon(Icons.history),
    label: Text(
      _onlyLines
          ? 'Bring back ${_lines(_tickedLines)}'
          : 'Bring back this version',
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = '${_day(widget.version.at)}, ${_time(widget.version.at)}';
    final content = _whole
        ? SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              kEditorInset,
              kSpace8,
              kEditorInset,
              kSpace24,
            ),
            child: widget.reader(widget.version.body),
          )
        : _changes(theme);
    if (widget.bar) {
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: kSpace16,
              vertical: kSpace8,
            ),
            child: Row(
              spacing: kSpace8,
              children: [
                Expanded(child: Text(name, style: theme.textTheme.titleMedium)),
                _toggle(),
                _button(),
              ],
            ),
          ),
          Expanded(child: content),
        ],
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: _TwoLines(name, widget.title),
        actions: [_toggle()],
      ),
      body: content,
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(kSpace12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: kSpace8,
            children: [
              Text(
                _onlyLines
                    ? 'The rest of the page stays as it is.'
                    : 'The page now is kept as a version too.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              _button(),
            ],
          ),
        ),
      ),
    );
  }

  static String _shown(ConflictBlock block) =>
      block.text.replaceAll('\r\n', '\n').trimRight();

  /// [text] of the block at [index], with its changed words in bold.
  TextSpan _marked(int index, String text) {
    const bold = TextStyle(fontWeight: FontWeight.w700);
    final parts = <TextSpan>[];
    var at = 0;
    for (final (:start, :end) in _words[index] ?? const <TextStretch>[]) {
      parts
        ..add(TextSpan(text: text.substring(at, start)))
        ..add(TextSpan(text: text.substring(start, end), style: bold));
      at = end;
    }
    return TextSpan(
      children: [
        ...parts,
        TextSpan(text: text.substring(at)),
      ],
    );
  }

  Widget _changes(ThemeData theme) => ListView.separated(
    padding: const EdgeInsets.symmetric(
      horizontal: kSpace16,
      vertical: kSpace8,
    ),
    itemCount: _blocks.length + 1,
    separatorBuilder: (_, _) => const SizedBox(height: kSpace8),
    itemBuilder: (context, index) => index == 0
        ? Text(
            _same
                ? 'This is the page as it is now.'
                : _blocks.any((block) => block.side == ConflictSide.remote)
                ? 'Compared with the page now. Tick lines to bring back only those.'
                : 'Compared with the page now.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          )
        : _block(theme, index - 1),
  );

  Widget _block(ThemeData theme, int index) {
    final scheme = theme.colorScheme;
    final block = _blocks[index];
    final count = block.lineCount;
    final lines = _shown(block);
    final text = lines.isNotEmpty
        ? lines
        : count == 1
        ? 'An empty line'
        : '$count empty lines';
    final grey = theme.textTheme.bodyMedium?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    if (block.side == ConflictSide.both) {
      final open = _opened.contains(index);
      return ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text('${_lines(count)} the same', style: grey),
        subtitle: open ? Text(text, style: grey) : null,
        trailing: Icon(open ? AppIcons.collapse : AppIcons.expand),
        onTap: () =>
            setState(() => open ? _opened.remove(index) : _opened.add(index)),
      );
    }
    final old = block.side == ConflictSide.remote;
    final moved = _moved.contains(index);
    final title = Text(
      switch ((old, moved)) {
        (true, false) => 'Only in this version',
        (true, true) => 'Moved since, still in the page',
        (false, false) => 'Added since',
        (false, true) => 'Moved here since',
      },
      style: theme.textTheme.labelMedium?.copyWith(
        color: old ? scheme.onPrimaryContainer : scheme.onSurfaceVariant,
      ),
    );
    final body = Text.rich(
      lines.isEmpty ? TextSpan(text: text) : _marked(index, lines),
      style: theme.textTheme.bodyMedium?.copyWith(
        color: old ? scheme.onPrimaryContainer : scheme.onSurface,
      ),
    );
    return Material(
      color: old ? scheme.primaryContainer : scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.all(Radius.circular(kRadiusMedium)),
        side: old ? BorderSide.none : BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: old
          ? CheckboxListTile(
              controlAffinity: ListTileControlAffinity.leading,
              value: _ticked.contains(index),
              onChanged: (tick) => setState(
                () => tick! ? _ticked.add(index) : _ticked.remove(index),
              ),
              title: title,
              subtitle: body,
            )
          : ListTile(
              // As wide as the checkbox of the others.
              leading: const SizedBox(width: kMinTapTarget),
              title: title,
              subtitle: body,
            ),
    );
  }
}
