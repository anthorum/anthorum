// Surface: editor
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anthorum_audio/anthorum_audio.dart' show audioDurationMs;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../page_versions.dart' show pageBody;
import 'package:anthorum_core/values.dart' show escapeMarkup;
import '../audio/audio_note_actions.dart';
import '../audio/audio_note_doc.dart';
import '../audio/audio_notes.dart';
import '../audio/processing_policy.dart';
import '../audio/take_spool.dart';
import '../audio/transcript_jobs.dart';
import '../audio_note_writes.dart';
import '../controlled_editor.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_ui/error_text.dart';
import 'package:anthorum_core/models.dart';
import '../scanner.dart';
import '../vault.dart';
import '../widgets/audio_inline_card.dart';
import '../widgets/audio_note_screen.dart';
import '../widgets/audio_sheets.dart';
import '../widgets/audio_shelf.dart';
import '../widgets/share_from_sheet.dart';
import '../workspace_controller.dart' show NoteDeletedException;
import 'home_flow.dart';

/// How many links to [asset] stand before the place where [before] became
/// [after].
int linksBeforeChange(String before, String after, String asset) {
  var same = 0;
  while (same < before.length &&
      same < after.length &&
      before.codeUnitAt(same) == after.codeUnitAt(same)) {
    same++;
  }
  return '/$asset'.allMatches(before.substring(0, same)).length;
}

/// [source] with link [nth] (from 0) of [of] to [from] pointing at [to]. With
/// fewer links by now nobody knows which one went: none is changed, because the
/// others show recordings of their own.
String withNthLink(String source, String from, String to, int nth, int of) {
  final links = '/$from'.allMatches(source).toList();
  if (links.length < of || nth >= links.length) return source;
  final link = links[nth];
  return source.replaceRange(link.start, link.end, '/$to');
}

/// What [AudioFlow] needs from the home screen besides [HomeHost].
abstract interface class AudioHost implements HomeHost {
  void applyMagic(MagicRequest request);

  Map<String, Future<void>> get attachTasks;

  void loadSource(String source);

  void queueAutosave();

  Future<Uint8List> compilePdf({
    required String source,
    required Map<String, Uint8List> files,
    String paper,
  });

  Future<void> deletePage(NoteRef ref);

  Future<void> handOutPdf(String name, Uint8List pdf);

  int get openGeneration;

  Future<bool> openNote(
    String path, {
    String? heading,
    String? passage,
    int? generation,
    bool rememberView,
    String? searchQuery,
    int? searchOffset,
  });

  Map<String, File> get pendingAttach;

  void processingJobWritten(Vault currentVault, String path);

  Future<void> refreshNoteAssets(String source, {bool force});

  Future<Set<String>> searchPaths(String query);

  Future<bool> shareFileBytes(
    String name,
    Uint8List bytes, {
    required String extension,
    required String mimeType,
  });

  Future<void> showProcessing();
}

/// Records, imports and opens audio notes, and draws the player card in a note.
class AudioFlow extends HomeFlow<AudioHost> {
  AudioFlow(super.home);

  /// Recordings whose chip is already in the note but whose file/note are
  /// still being written (startup index and sync can delay SAF writes for
  /// minutes): playback and the waveform read from memory meanwhile.
  final Map<String, ({Uint8List bytes, List<int> peaks})> _pendingAudio = {};

  final Map<String, Future<void>> _audioNoteTasks = {};

  Widget audioShelf(List<NoteRef> notes, ListHost host) => AudioShelf(
    notes: notes,
    host: host,
    searchPaths: home.searchPaths,
    onOpen: (note) => unawaited(openAudioNote(note)),
    onDelete: (note) => unawaited(home.deletePage(note)),
  );

  Future<void> recordAudioNote({bool inline = false}) async {
    if (toldReader(context, workspace)) return;
    final spool = readyTakeSpool ?? await appTakeSpool();
    if (!context.mounted) return;
    final id = workspace.entry?.id;
    final take = await showAudioRecorder(
      context,
      // Mid-recording parts save quietly; only the last one opens its note.
      onPart: (part) => _saveTake(part, inline: inline, open: false),
      beginPart: spool == null || id == null
          ? null
          : (at) => spool.begin(id, at),
    );
    if (take == null || !mounted) return;
    await _saveTake(take, inline: inline);
  }

  Future<bool> _saveTake(
    AudioTake take, {
    bool inline = false,
    bool open = true,
  }) => _createAudioNote(
    take.bytes,
    take.extension,
    peaks: take.peaks,
    durationMs: take.durationMs,
    inline: inline,
    at: take.startedAt,
    open: open,
    spooled: take.spooled,
  );

  /// Saves the recordings the app was closed on before the vault had them.
  Future<void> saveLeftTakes() async {
    final id = workspace.entry?.id;
    // Who only reads the vault can't save them: they wait until that changes.
    await workspace.reloadGroupRole();
    if (id == null || workspace.groupReadOnly) return;
    var saved = 0, unreadable = 0;
    for (final left in await (await appTakeSpool())?.left(id) ?? const []) {
      if (!context.mounted || workspace.entry?.id != id) return;
      final Uint8List raw;
      try {
        raw = await left.file.readAsBytes();
      } on FileSystemException catch (error, stack) {
        // Tried again at the next start; the others go on.
        _saveFailed('read a recording', error, stack);
        continue;
      }
      if (audioDurationMs(raw) == null) {
        if (raw.isNotEmpty) unreadable++;
        left.drop();
        continue;
      }
      final take = finishTake(raw, const [], left.startedAt, left);
      try {
        if (await _saveTake(take, open: false)) saved++;
      } catch (error, stack) {
        // Tried again at the next start; the others go on.
        _saveFailed('save a recording', error, stack);
      }
    }
    if (context.mounted && saved > 0) {
      showSnack(
        context,
        'Saved $saved unfinished recording${saved == 1 ? '' : 's'}',
      );
    }
    if (context.mounted && unreadable > 0) {
      showSnack(
        context,
        unreadable == 1
            ? 'An unfinished recording had no sound and was not saved'
            : '$unreadable unfinished recordings had no sound and were not saved',
      );
    }
  }

  /// Magic > Audio: record or import, then drop the player card into the open
  /// note (the day's page, say) instead of navigating away.
  Future<void> insertAudio() async {
    final choice = await showAppSheet<bool>(
      context,
      builder: (context) => AppSheet(
        title: 'Recordings',
        children: [
          ListTile(
            leading: const Icon(Icons.mic),
            title: const Text('Record'),
            onTap: () => Navigator.pop(context, true),
          ),
          ListTile(
            leading: const Icon(Icons.audio_file_outlined),
            title: const Text('Import file'),
            onTap: () => Navigator.pop(context, false),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    await (choice
        ? recordAudioNote(inline: true)
        : importAudioNote(inline: true));
  }

  /// The player card for an audio attachment in a note body.
  Widget audioCard(String assetPath, String label) {
    final v = vault!;
    final pending = _pendingAudio[assetPath];
    final note = audioNoteOf(index, assetPath);
    return AudioInlineCard(
      key: ValueKey(assetPath),
      label: label,
      // Read from the file, not the index: the index is empty for minutes at
      // startup, and the chip must show its state at once.
      status: () async {
        final path =
            note?.path ?? 'notes/${audioAssetNote(assetPath).title}.typ';
        if (!await v.storage.existsNow(path)) {
          return (transcribed: false, translated: false, alias: null);
        }
        final text = utf8.decode(await v.storage.readBytesNow(path));
        final aliases = scanNote(path, text).aliases;
        return (
          transcribed: parseTranscript(text).isNotEmpty,
          translated: translationLangs(text).isNotEmpty,
          alias: aliases.isEmpty ? null : aliases.first,
        );
      },
      peaks: pending?.peaks ?? decodePeaks(note?.properties['peaks']),
      readPeaks: () => readPeakSidecar(assetPath, v.storage.readBytesNow),
      onPeaks: (peaks) =>
          unawaited(writePeakSidecar(assetPath, peaks, v.storage.writeBytes)),
      readBytes: () async =>
          _pendingAudio[assetPath]?.bytes ??
          await v.storage.readBytesNow(assetPath),
      extension: assetPath.split('.').last,
      onExpand: (tab) => openAudioAsset(assetPath, tab: tab),
    );
  }

  /// The player just put on [page] shows [to]: the name [from] belongs to a
  /// recording that came from another device. [nth]: which one on the page is
  /// ours, [of] how many. Throws when the page was not written.
  Future<void> _renameChip(
    Vault opened,
    String? page,
    String from,
    String to,
    int nth,
    int of,
  ) async {
    if (_pendingAudio[from] case final pending?) _pendingAudio[to] = pending;
    var found = true;
    String renamed(String source) {
      final next = withNthLink(source, from, to, nth, of);
      found = next != source;
      return next;
    }

    void say() {
      if (found || !context.mounted) return;
      showSnack(
        context,
        'The recording is saved as ${to.split('/').last}. Its page changed '
        'meanwhile: check which recording the player there opens.',
      );
    }

    if (page == null) return;
    if (!identical(vault, opened)) throw const OtherVaultOpen();
    if (note == page) {
      workspace.flushEditor?.call();
      home.loadSource(renamed(currentSource()));
      home.queueAutosave();
      return say();
    }
    try {
      if (await workspace.mutateNote(page, renamed)) return say();
    } on NoteDeletedException {
      return; // The player went with its page.
    }
    throw StateError('The page with the player was not written');
  }

  /// Saves that failed, by recording. Each holds its sound in memory, which may
  /// be the only copy, so one message taking the place of another loses none:
  /// Try again starts them all, and one of another vault says where it belongs.
  /// The next save that works starts only those of the [openVault].
  final _unsaved = <String, (String? vaultId, VoidCallback save)>{};

  /// The vault of each file that is not copied yet.
  final _owners = <String, String?>{};

  /// Told each file that is in its vault now.
  void Function(String path)? onSaved;

  /// Whether [path] is not copied yet, into a vault that is not open.
  bool waitsElsewhere(String path) {
    final owner = _owners[path];
    return owner != null && owner != workspace.entry?.id;
  }

  void saveUnsaved({bool openVault = false}) {
    final open = workspace.entry?.id;
    for (final asset in [..._unsaved.keys]) {
      final (vaultId, save) = _unsaved[asset]!;
      if (openVault && vaultId != open) continue;
      _unsaved.remove(asset);
      save();
    }
  }

  /// Tells the user a background save started and how it ended, and keeps
  /// the pending bytes servable until the copy lands. [vaultId] is the vault it
  /// belongs to, the open one when not given.
  void trackSave(
    String label,
    String path,
    Future<void> work, {
    VoidCallback? retry,
    String? vaultId,
    String? done,
  }) {
    // Taken now: "Saving" gives way to how it ended, also on another page.
    final messenger = context.mounted ? ScaffoldMessenger.of(context) : null;
    if (context.mounted) showSnack(context, 'Saving $label…');
    final owner = _owners[path] = vaultId ?? workspace.entry?.id;
    home.attachTasks[path] = work
        .then<void>(
          (_) {
            messenger?.removeCurrentSnackBar();
            if (context.mounted) showSnack(context, done ?? 'Saved $label');
            saveUnsaved(openVault: true);
          },
          onError: (Object error, StackTrace stack) {
            messenger?.removeCurrentSnackBar();
            if (retry != null) _unsaved[path] = (owner, retry);
            _saveFailed('save $label', error, stack, again: retry != null);
          },
        )
        .whenComplete(() {
          home.attachTasks.remove(path);
          // Its name stays taken while the copy waits for another try.
          if (!_unsaved.containsKey(path)) {
            home.pendingAttach.remove(path);
            _owners.remove(path);
            onSaved?.call(path);
          }
          if (context.mounted) home.refreshNoteAssets(currentSource());
        });
  }

  /// With [again] the message stays until it is answered.
  void _saveFailed(
    String doing,
    Object error,
    StackTrace stack, {
    bool again = false,
  }) {
    unawaited(AppLog.instance?.record(doing, error, stack));
    if (!mounted) return;
    showSnack(
      context,
      errorText(error, doing: doing),
      action: again
          ? SnackBarAction(label: 'Try again', onPressed: saveUnsaved)
          : null,
      persist: again,
    );
  }

  /// A file shared from another app (voice recorder, call recording). Throws
  /// when it was not saved.
  Future<void> saveSharedAudio(File source, {String? sourceApp}) =>
      _createAudioNote(
        null,
        source.path.split('.').last.toLowerCase(),
        source: source,
        shared: true,
        sourceApp: sourceApp,
      );

  Future<void> importAudioNote({bool inline = false}) async {
    if (toldReader(context, workspace)) return;
    final picked = await FilePicker.pickFiles(type: FileType.audio);
    final source = picked.isEmpty ? null : picked.single.path;
    if (source == null || !context.mounted) return;
    final extension = source.split('.').last.toLowerCase();
    if (!isAudioPath('.$extension')) {
      showSnack(context, 'Not an audio file: .$extension');
      return;
    }
    final bytes = await File(source).readAsBytes();
    await _createAudioNote(
      bytes,
      extension,
      peaks: extension == 'wav' ? await wavPeaks(bytes) : const [],
      durationMs: audioDurationMs(bytes),
      inline: inline,
    );
  }

  /// One recording = file under assets/audio + a `kind: audio` note whose id,
  /// title and file name all carry the same timestamp stamp. False when it was
  /// not saved: the sound stays in memory for Try again, and in [spooled] for
  /// the next start.
  Future<bool> _createAudioNote(
    Uint8List? bytes,
    String extension, {
    File? source,
    List<int> peaks = const [],
    int? durationMs,
    bool inline = false,
    DateTime? at,
    bool open = true,
    bool shared = false,
    String? sourceApp,
    SpooledTake? spooled,
  }) async {
    final v = vault;
    if (v == null) return false;
    final now = at ?? DateTime.now();
    var place = audioNotePlace(now, extension);
    // The inline path must not wait on SAF (an `exists` call queues behind
    // the index), so it avoids collisions from what this session has used.
    if (inline
        ? _pendingAudio.containsKey(place.asset) ||
              _audioNoteTasks.containsKey(place.asset)
        : await v.storage.exists(place.asset) &&
              // The same sound: a save that was cut short.
              (bytes == null ||
                  !listEquals(await v.storage.readBytes(place.asset), bytes))) {
      place = audioNotePlace(now, extension, withMillis: true);
    }
    final asset = place.asset;
    final target = vaultOfTake(workspace, v);
    final vaultId = workspace.entry?.id;
    final chipPage = note;
    var chip = 0;
    var chips = 0;
    var chipIsOther = false;
    Future<String> persist() async {
      // [inline] did not look at the vault: another device can have started a
      // recording in the same second.
      if (inline && place.asset == asset) {
        final storage = target().storage;
        if (await storage.exists(asset) &&
            !listEquals(await storage.readBytes(asset), bytes)) {
          place = audioNotePlace(now, extension, withMillis: true);
          chipIsOther = true;
          if (context.mounted) {
            showSnack(
              context,
              'Another recording has this name. Yours is on the page '
              '${place.title}.',
            );
          }
        }
      }
      final path = await writeAudioNote(
        workspace,
        target(),
        place,
        bytes: bytes,
        source: source,
        peaks: peaks,
        durationMs: durationMs,
        sourceApp: sourceApp,
      );
      // After the sound is in the vault: this page may refuse the change.
      if (chipIsOther) {
        await _renameChip(target(), chipPage, asset, place.asset, chip, chips);
        chipIsOther = false;
      }
      spooled?.drop();
      // Not awaited: a refresh can take minutes; the note has its own source.
      unawaited(workspace.refreshIndex(updateStatus: false, always: true));
      return path;
    }

    if (inline) {
      // Chip first: the user sees the take land at once, the slow writes
      // follow in the background.
      _pendingAudio[asset] = (bytes: bytes!, peaks: peaks);
      final before = currentSource();
      home.applyMagic(
        MagicRequest(
          action: MagicAction.attachment,
          value: '/$asset',
          kind: 'audio',
        ),
      );
      chip = linksBeforeChange(before, currentSource(), asset);
      chips = '/$asset'.allMatches(currentSource()).length;
      void start() {
        final work = persist().then((_) {
          _pendingAudio.remove(asset);
          _pendingAudio.remove(place.asset);
        });
        trackSave('recording', asset, work, retry: start, vaultId: vaultId);
        // A block: with `=>` it would give back this future and wait for itself.
        _audioNoteTasks[asset] = home.attachTasks[asset]!.whenComplete(() {
          _audioNoteTasks.remove(asset);
        });
      }

      start();
      return true;
    }
    Future<void> show(String path) async {
      final note =
          index?.notesByPath[path] ??
          scanNote(path, await workspace.readNote(path));
      if (mounted) await openAudioNote(note);
      if (shared && mounted) {
        unawaited(_askShareSender(path, target(), app: sourceApp));
      }
    }

    // A later try offers its page: the person does something else by then.
    Future<bool> run({bool again = false}) async {
      final String path;
      try {
        path = await persist();
      } catch (error, stack) {
        // The caller says so and keeps the share, which outlives the app; a
        // retry in memory would not.
        if (shared) rethrow;
        _unsaved[asset] = (vaultId, () => unawaited(run(again: true)));
        _saveFailed('save the recording', error, stack, again: true);
        return false;
      }
      saveUnsaved(openVault: true);
      if (!open || !context.mounted) return true;
      try {
        if (!again) {
          await show(path);
          return true;
        }
        final saved = vault;
        showSnack(
          context,
          'Saved ${place.title}',
          action: SnackBarAction(
            label: 'Open',
            onPressed: () {
              if (mounted && identical(vault, saved)) {
                unawaited(
                  show(path).onError(
                    (Object error, stack) =>
                        _saveFailed('open the recording', error, stack),
                  ),
                );
              }
            },
          ),
        );
        return true;
      } catch (error, stack) {
        // It is saved: only its page did not open.
        _saveFailed('open the recording', error, stack);
        return true;
      }
    }

    return run();
  }

  Future<void> openAudioNote(
    NoteRef note, {
    AudioTab? tab,
    int? generation,
  }) async {
    final v = vault;
    if (v == null) return;
    List<String> selectedLanguages = const [];
    try {
      selectedLanguages = (await readAudioPolicy(v.storage)).translateTo;
    } catch (_) {}
    if (!context.mounted ||
        vault != v ||
        (generation != null && generation != home.openGeneration)) {
      return;
    }
    final closed = Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (audioContext) => AudioNoteScreen(
          onOpenProcessing: () => unawaited(home.showProcessing()),
          note: note,
          initialTab: tab,
          selectedLanguages: selectedLanguages,
          transcriptLangs: (audio) => transcriptJobLangs(v.storage, audio),
          onChanged: () => unawaited(
            workspace.refreshIndex(updateStatus: false, always: true),
          ),
          readSource: v.storage.readText,
          readBytes: v.storage.readBytesNow,
          writeBytes: v.storage.writeBytes,
          mutate: workspace.mutateNote,
          onExport: (title, content, format) async {
            if (!context.mounted || vault != v) return;
            if (format == AudioExportFormat.pdf) {
              showSnack(audioContext, 'Building PDF…');
              final pdf = await home.compilePdf(
                source: content,
                files: const {},
                paper: vaultRegistry?.pdfPaper ?? 'a4',
              );
              if (!context.mounted || vault != v) return;
              await home.handOutPdf(title, pdf);
            } else {
              await home.shareFileBytes(
                title,
                Uint8List.fromList(utf8.encode(content)),
                extension: 'md',
                mimeType: 'text/markdown',
              );
            }
          },
          onOpenAsPage: (language, lines) async {
            if (!context.mounted || vault != v) return;
            final path = await createAudioTextPage(
              workspace,
              note,
              language,
              lines,
            );
            if (!context.mounted || vault != v || !audioContext.mounted) return;
            if (!await home.openNote(path)) {
              throw StateError('Could not open text page');
            }
            if (audioContext.mounted) Navigator.pop(audioContext);
            unawaited(workspace.refreshIndex(always: true));
          },
          transcriptStatus: (audio) => transcriptJobStatus(v.storage, audio),
          requestTranscript: (audio, note) async {
            await enqueueTranscript(
              v.storage,
              audioPath: audio,
              notePath: note,
              retryDone: true,
            );
            home.processingJobWritten(v, transcriptJobPath(audio));
          },
          transcriptLang: (audio) => transcriptJobLang(v.storage, audio),
          translationStatus: (audio, target) =>
              translationJobStatus(v.storage, audio, target),
          requestTranslation: (audio, note, target, source, sourceLangs) async {
            await enqueueTranslation(
              v.storage,
              audioPath: audio,
              notePath: note,
              target: target,
              sourceLang: source,
              sourceLangs: sourceLangs,
            );
            home.processingJobWritten(v, translationJobPath(audio, target));
          },
        ),
      ),
    );
    unawaited(closed);
  }

  /// Opens the comment/waveform screen for any audio file in the vault, e.g.
  /// a lesson's mp3. The first open creates a `kind: audio` note for it with
  /// a deterministic id and path (two devices opening the same file converge
  /// on one note) and a link back to the note whose chip was tapped.
  Future<void> openAudioAsset(
    String assetPath, {
    AudioTab? tab,
    bool open = true,
    bool shared = false,
    String? sourceApp,
  }) async {
    final v = vault;
    if (v == null) return;
    final origin = workspace.note == null
        ? null
        : index?.notesByPath[workspace.note!];
    if (open) showSnack(context, 'Opening audio…');
    if (shared) await home.attachTasks[assetPath];
    await _audioNoteTasks[assetPath];
    if (!mounted || vault != v) return;
    if (audioNoteOf(index, assetPath) case final n?) {
      if (open) await openAudioNote(n, tab: tab);
      if (shared && mounted) {
        unawaited(_askShareSender(n.path, v, app: sourceApp));
      }
      return;
    }
    final (:id, :title) = audioAssetNote(assetPath);
    try {
      final path = await (_assetPages[assetPath] ??=
          _assetPage(
            assetPath,
            origin: origin,
            sourceApp: sourceApp,
          ).whenComplete(() {
            _assetPages.remove(assetPath);
          }));
      if (!mounted) return;
      if (open) {
        await openAudioNote(
          tab: tab,
          NoteRef(
            id: id,
            path: path,
            title: title,
            kind: 'audio',
            outgoingLinks: const [],
          ),
        );
      }
      if (shared && mounted) {
        unawaited(_askShareSender(path, v, app: sourceApp));
      }
    } catch (error, stack) {
      _saveFailed('open the recording', error, stack);
    }
  }

  /// The page being made for a recording, so a second tap waits for it.
  final _assetPages = <String, Future<String>>{};

  /// The page of the recording [assetPath] that the index has not seen yet:
  /// the one made a moment ago, else a new one.
  Future<String> _assetPage(
    String assetPath, {
    NoteRef? origin,
    String? sourceApp,
  }) async {
    final (:id, :title) = audioAssetNote(assetPath);
    final base = assetPath
        .split('/')
        .last
        .replaceFirst(RegExp(r'\.[^.]+$'), '');
    final made = workspace.recentNotePaths[id];
    if (made != null &&
        await workspace.vault!.storage.exists(made) &&
        audioPathOf(await workspace.readNote(made)) == assetPath) {
      return made;
    }
    var path = await workspace.createPage(title, kind: 'audio', id: id);
    var before = await workspace.readNote(path);
    if (audioPathOf(before) != assetPath && scanNote(path, before).id != id) {
      // A page of the person's own, or of a recording with the same name.
      path = await workspace.createPage(
        title,
        kind: 'audio',
        id: id,
        exclusive: true,
      );
      before = await workspace.readNote(path);
    }
    // A page of this id without its recording is what a stopped try left.
    if (audioPathOf(before) != assetPath) {
      final written = await workspace.mutateNote(path, (current) {
        if (audioPathOf(current) == assetPath) return current;
        final body = audioNoteBody(
          assetPath,
          base,
          fromId: origin != null && origin.kind != 'audio' ? origin.id : null,
          fromTitle: origin?.title,
        );
        // Words on it are the person's, who took the player out. A page just
        // made has its title alone.
        final words = pageBody(current).trim();
        if (words.isNotEmpty && words != '= ${escapeMarkup(title)}') {
          return '${current.trimRight()}\n$body';
        }
        final header = replaceNoteHeader(
          current,
          NoteMetadataDraft(
            id: id,
            title: title,
            kind: 'audio',
            properties: {'source_app': ?sourceApp},
          ),
        );
        return header + body;
      });
      if (!written) throw StateError('Its note was not written');
      unawaited(workspace.refreshIndex(updateStatus: false, always: true));
    }
    return path;
  }

  Future<void> _askShareSender(String path, Vault target, {String? app}) async {
    final recent = await readShareRecents(app: app);
    final notes = index?.notes ?? const <NoteRef>[];
    if (!context.mounted || vault != target) return;
    final person = await showAppSheet<NoteRef>(
      context,
      isScrollControlled: true,
      builder: (_) => ShareFromSheet(notes: notes, recent: recent, app: app),
    );
    if (person == null || !context.mounted || vault != target) return;
    var sender = person;
    if (person.path.isEmpty) {
      // The Create person row: the page exists only after the user tapped it.
      try {
        final created = await workspace.createPage(
          person.title,
          kind: 'person',
          exclusive: true,
        );
        await workspace.refreshIndex(updateStatus: false, always: true);
        final made = index?.notesByPath[created];
        if (made == null) throw StateError('not indexed');
        sender = made;
      } catch (_) {
        if (context.mounted) showSnack(context, 'Could not create person');
        return;
      }
    }
    try {
      if (!await workspace.mutateNote(
        path,
        (source) => addShareSender(source, sender),
      )) {
        throw StateError('Could not update note');
      }
      try {
        await rememberSharePerson(sender.id, app: app);
      } catch (_) {}
      unawaited(workspace.refreshIndex(updateStatus: false, always: true));
    } catch (error, stack) {
      _saveFailed('save the sender', error, stack);
    }
  }
}
