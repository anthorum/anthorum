bool isSyncableVaultPath(String path) =>
    !path.endsWith('.local.json') &&
    // The diagram package is written from app assets on every device and only print uses
    // it; syncing it added folders to walk on every poll (W64 regression: +3 PROPFINDs a poll).
    // Its name was tylog-diagram until 0.48.0; vaults still hold that folder.
    !path.startsWith('_system/packages/anthorum-diagram/') &&
    !path.startsWith('_system/packages/tylog-diagram/') &&
    // Derived graph claims are rebuilt by each device from its own sources
    // (docs/graph-format.md section 9 item 1); syncing them would conflict.
    path != '_system/derived/graph@1' &&
    !path.startsWith('_system/derived/graph@1/') &&
    !path
        .split('/')
        .any(
          (name) =>
              const [
                '.git',
                '.rag',
                'build',
                '.DS_Store',
                'Thumbs.db',
                'desktop.ini',
                '.directory',
              ].contains(name) ||
              // The copy `anthorum export` prints from; it stays when killed.
              name.startsWith('.') && name.endsWith('.export.typ') ||
              name.startsWith('._'),
        ) &&
    const [
      'boards/',
      'daily/',
      'notes/',
      'projects/',
      'articles/',
      'screenshots/',
      // Event notes made from calendar classes (calendar_feeds.dart).
      'events/',
      'assets/',
      'outputs/',
      // Digitisation's text notes (scan_archive.dart); photos and records are in assets/.
      'scans/',
      'collections/',
      '_system/',
    ].any((prefix) => path.startsWith(prefix));
