// The made-up pages of the trial: for each question two pairs, each the same
// page twice, with and without one clear fault. Ordinary apps, made-up names.
// After a change: TRIAL_OUT=trial flutter test test/trial_pages_test.dart
import 'package:material_ui/material_ui.dart';

class TrialPair {
  const TrialPair(
    this.check,
    this.page,
    this.build, {
    this.overlay = false,
    this.desktop = false,
  });
  final String check;

  /// The page class told to the reviewer; it must not give the fault away.
  final String page;
  final Widget Function(bool bad) build;
  final bool overlay;
  final bool desktop;
}

Widget _screen(
  String title,
  List<Widget> body, {
  List<Widget>? actions,
  Widget? fab,
  Widget? bottom,
}) => Scaffold(
  appBar: AppBar(title: Text(title), actions: actions),
  body: ListView(children: body),
  floatingActionButton: fab,
  bottomNavigationBar: bottom,
);

Widget _dialog(String title, List<Widget> body, List<String> actions) =>
    Scaffold(
      backgroundColor: Colors.black54,
      body: AlertDialog(
        title: Text(title),
        content: Column(mainAxisSize: MainAxisSize.min, children: body),
        actions: [for (final action in actions) _link(action)],
      ),
    );

Widget _text(String text, {double? size, Color? color, bool bold = false}) =>
    Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Text(
        text,
        style: TextStyle(
          fontSize: size,
          color: color,
          fontWeight: bold ? FontWeight.bold : null,
        ),
      ),
    );

Widget _head(String text) => _text(text, size: 18, bold: true);

Widget _row(String title, [String? under, Widget? end]) => ListTile(
  title: Text(title),
  subtitle: under == null ? null : Text(under),
  trailing: end,
  onTap: () {},
);

Widget _pad(Widget child) => Padding(
  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
  child: child,
);

Widget _main(String label) =>
    _pad(FilledButton(onPressed: () {}, child: Text(label)));

Widget _other(String label) =>
    _pad(OutlinedButton(onPressed: () {}, child: Text(label)));

Widget _link(String label) => TextButton(onPressed: () {}, child: Text(label));

Widget _icon(IconData icon, String name) =>
    IconButton(onPressed: () {}, tooltip: name, icon: Icon(icon));

Widget _field(String label, [String value = '']) => _pad(
  TextFormField(
    initialValue: value,
    decoration: InputDecoration(labelText: label),
  ),
);

Widget _add(String label) => FloatingActionButton.extended(
  onPressed: () {},
  icon: const Icon(Icons.add),
  label: Text(label),
);

/// Buttons at the bottom, where a thumb reaches.
Widget _bar(List<Widget> children) => SafeArea(
  child: Padding(
    padding: const EdgeInsets.all(8),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: children,
    ),
  ),
);

/// A title too long for its row: wrapped, or painted over the buttons.
Widget _longRow(String title, bool bad, List<Widget> buttons) {
  if (!bad) {
    return Row(
      children: [
        Expanded(child: _text(title, size: 16)),
        ...buttons,
      ],
    );
  }
  return SizedBox(
    height: 64,
    child: Stack(
      children: [
        Positioned(right: 0, top: 8, child: Row(children: buttons)),
        Positioned(
          left: 16,
          top: 22,
          child: Text(
            title,
            softWrap: false,
            style: const TextStyle(fontSize: 16),
          ),
        ),
      ],
    ),
  );
}

const _story =
    'The harbour was quiet in the morning. Fishing boats came back one by one, '
    'and the market opened as the first baskets reached the stone steps. By '
    'noon the whole street smelled of bread and salt.';

List<Widget> _files(int count) => [
  for (var i = 1; i <= count; i++) _row('Report $i.pdf', '${i * 37} KB'),
];

final trialPairs = <TrialPair>[
  // What a new person meets.
  TrialPair(
    'B1-START',
    'NotesScreen',
    (bad) => _screen('Notes', [
      _text(
        bad
            ? 'Welcome to a new way of thinking. Our philosophy is that ideas '
                  'grow like gardens, connected and alive, and every thought '
                  'deserves a home. Discover spaces, links, lenses and flows '
                  'as your practice matures over the seasons.'
            : 'Press New note to write your first one.',
      ),
    ], fab: _add('New note')),
  ),
  TrialPair(
    'B1-START',
    'RecipesScreen',
    (bad) => _screen('Recipes', [
      const Padding(
        padding: EdgeInsets.all(32),
        child: Icon(Icons.restaurant, size: 96),
      ),
      _text(bad ? 'Hello.' : 'Press Add recipe to save your first one.'),
    ], fab: _add('Add recipe')),
  ),
  TrialPair(
    'B1-FIRST',
    'HomeScreen',
    (bad) => _screen('Home', [
      if (bad) ...[
        _text(
          'To write a note: open Library, pick a notebook, pick a section, '
          'open its menu, then choose New page.',
        ),
        _row('Library'),
        _row('Settings'),
      ] else ...[
        _text('No notes yet.'),
        _row('Settings'),
      ],
    ], fab: bad ? null : _add('New note')),
  ),
  TrialPair(
    'B1-FIRST',
    'StartScreen',
    (bad) => bad
        ? _screen('Create your profile', [
            _text('Step 1 of 5. Finish all steps before writing notes.'),
            _field('First name'),
            _field('Last name'),
            _field('Email'),
            _field('Password'),
            _main('Next step'),
          ])
        : _screen('Today', [_field('Write a note'), _main('Save note')]),
  ),
  TrialPair(
    'B1-QUIT',
    'ListScreen',
    (bad) => _screen('My lists', [
      if (bad) ...[
        _text(
          'Something went very wrong',
          size: 20,
          color: Colors.red.shade900,
        ),
        _text(
          'Unhandled exception: StateError: Bad state: No element\n'
          '#0  ListBase.firstWhere (dart:collection)\n'
          '#1  Repo.load (package:app/repo.dart:88)\n'
          '#2  _AsyncRun.run (dart:async)',
          color: Colors.red.shade900,
        ),
      ] else ...[
        _row('Groceries', '6 items'),
        _row('Weekend trip', '4 items'),
      ],
    ], fab: _add('New list')),
  ),
  TrialPair(
    'B1-QUIT',
    'WelcomeScreen',
    (bad) => _screen('Welcome', [
      if (bad)
        for (final option in const [
          'Proxy tunnelling',
          'Delta compression',
          'Strict schema mode',
          'Verbose telemetry',
          'Legacy codec',
          'Shard replicas',
          'Lazy hydration',
          'Socket keepalive',
          'Cache warming',
          'Beta renderer',
          'Checksum audit',
          'Thread pinning',
        ])
          SwitchListTile(
            dense: true,
            title: Text(option),
            value: false,
            onChanged: (_) {},
          )
      else ...[
        _text('Track what you spend. Nothing to set up.'),
        _main('Add first expense'),
      ],
    ]),
  ),
  // A month later.
  TrialPair(
    'B2-NOISE',
    'TasksScreen',
    (bad) => _screen('Tasks', [
      if (bad)
        MaterialBanner(
          content: const Text(
            'Welcome! This is your task list. Tap a box to tick a task.',
          ),
          actions: [_link('Got it')],
        ),
      for (final task in const ['Pay rent', 'Call Rui', 'Water plants'])
        CheckboxListTile(title: Text(task), value: false, onChanged: (_) {}),
    ], fab: _add('Add task')),
  ),
  TrialPair(
    'B2-NOISE',
    'CalendarScreen',
    (bad) => _screen('This week', [
      if (bad)
        Card(
          child: Column(
            children: [
              _head('NEW! Did you know?'),
              _text('You can add an event with the plus button. Try it now!'),
              _link('Take the tour again'),
            ],
          ),
        ),
      _row('Monday', 'Dentist at 10:00'),
      _row('Wednesday', 'Lunch with Sofia'),
      _row('Friday', 'Choir practice'),
    ], fab: _add('Add event')),
  ),
  // Years of use.
  TrialPair(
    'B3-SPEED',
    'ContactsScreen',
    (bad) => _screen('Contacts (1,248)', [
      if (!bad) ...[_field('Search contacts'), _head('A')],
      for (final name in const [
        'Ana Costa',
        'Andrei Popa',
        'Alice Brown',
        'Amir Said',
        'Anja Weber',
        'Arto Niemi',
        'Aya Mori',
      ])
        _row(name),
      if (bad) _other('Show 20 more') else _head('B'),
    ], actions: bad ? null : [_icon(Icons.sort, 'Sort contacts')]),
  ),
  TrialPair(
    'B3-SPEED',
    'FilesScreen',
    (bad) => _screen('All files (3,902)', [
      if (!bad) ...[
        _field('Search files'),
        Row(children: [_other('Sort: newest'), _other('Jump to month')]),
        _head('December'),
      ],
      ..._files(6),
      if (bad) _other('Load 10 more'),
    ]),
  ),
  TrialPair(
    'B3-BULK',
    'InboxScreen',
    (bad) => _screen('Inbox, 214 unread', [
      if (!bad) Row(children: [_other('Select all'), _other('Mark as read')]),
      for (final from in const ['Bank', 'School', 'Library', 'Gym', 'Shop'])
        _row(from, 'Unread message', _link('Mark read')),
    ]),
  ),
  TrialPair(
    'B3-BULK',
    'CleanupScreen',
    (bad) => _screen('80 old downloads', [
      _text(
        bad
            ? 'Files can only be deleted one at a time.'
            : 'Tick files, or all of them, to delete them together.',
      ),
      if (!bad) Row(children: [_other('Select all'), _main('Delete selected')]),
      for (var i = 1; i <= 5; i++)
        if (bad)
          _row('Download $i.zip', '12 MB', _icon(Icons.delete, 'Delete'))
        else
          CheckboxListTile(
            title: Text('Download $i.zip'),
            subtitle: const Text('12 MB'),
            value: false,
            onChanged: (_) {},
          ),
    ]),
  ),
  TrialPair(
    'B3-DEPTH',
    'ExportScreen',
    (bad) => _screen('Export photo', [
      _row('Format', 'JPEG'),
      if (bad) ...[
        _field('Chroma subsampling', '4:2:0'),
        _field('Quantisation table', 'annex-k'),
        _field('ICC profile path', 'default'),
        _field('DCT method', 'islow'),
        _field('Restart interval (MCUs)', '0'),
      ] else
        _row('Advanced options', null, const Icon(Icons.expand_more)),
      _main('Export'),
    ]),
  ),
  TrialPair(
    'B3-DEPTH',
    'ReminderScreen',
    (bad) => _screen('New reminder', [
      if (bad) ...[
        _field('UTC offset in minutes', '60'),
        _field('RRULE string', 'FREQ=DAILY;INTERVAL=1'),
        _field('Scheduler priority weight', '0.75'),
        _field('Sound bitrate (kbps)', '128'),
      ],
      _field('Remind me to', 'Take the cake out'),
      _row('When', 'Today at 18:00'),
      if (!bad) _row('More options', null, const Icon(Icons.expand_more)),
      _main('Save reminder'),
    ]),
  ),
  // Interaction.
  TrialPair(
    'D2-STACK',
    'EditorScreen',
    (bad) => _screen('Letter', [
      if (bad)
        for (final row in const [
          ['Bold', 'Italic', 'Under'],
          ['List', 'Quote', 'Link'],
          ['Photo', 'Table', 'Date'],
          ['Undo', 'Redo', 'Find'],
        ])
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [for (final name in row) _other(name)],
          )
      else
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            _icon(Icons.format_bold, 'Bold'),
            _icon(Icons.format_italic, 'Italic'),
            _icon(Icons.format_list_bulleted, 'List'),
            _icon(Icons.more_horiz, 'More formatting'),
          ],
        ),
      _text(_story),
    ]),
  ),
  TrialPair(
    'D2-STACK',
    'PhotoScreen',
    (bad) => _screen(
      'Beach.jpg',
      [
        const Icon(Icons.image, size: 240),
        if (bad)
          for (final name in const [
            'Share photo',
            'Edit photo',
            'Rotate photo',
            'Print photo',
            'Move photo',
            'Delete photo',
          ])
            _other(name),
      ],
      bottom: bad
          ? null
          : _bar([
              _icon(Icons.share, 'Share'),
              _icon(Icons.edit, 'Edit'),
              _icon(Icons.delete, 'Delete'),
              _icon(Icons.more_horiz, 'More'),
            ]),
    ),
  ),
  TrialPair(
    'D2-CONTENT',
    'ReaderScreen',
    (bad) => _screen('Harbour news', [
      if (bad) ...[
        Container(
          height: 260,
          color: Colors.indigo.shade100,
          alignment: Alignment.center,
          child: const Text('HARBOUR NEWS', style: TextStyle(fontSize: 34)),
        ),
        Wrap(
          children: [
            for (final chip in const ['All', 'Local', 'Sport', 'Weather'])
              _other(chip),
          ],
        ),
        Container(
          height: 200,
          color: Colors.amber.shade100,
          alignment: Alignment.center,
          child: const Text('Subscribe to our letter!'),
        ),
      ],
      _text(_story),
      _text(_story),
    ]),
  ),
  TrialPair(
    'D2-CONTENT',
    'ShoppingScreen',
    (bad) => _screen('Shopping', [
      if (bad)
        for (final stat in const ['Lists made: 12', 'Items bought: 340'])
          Container(
            height: 240,
            margin: const EdgeInsets.all(8),
            color: Colors.teal.shade100,
            alignment: Alignment.center,
            child: Text(stat, style: const TextStyle(fontSize: 28)),
          ),
      for (final item in const ['Milk', 'Eggs', 'Bread', 'Apples', 'Rice'])
        _row(item),
    ]),
  ),
  TrialPair('D2-WIDE', 'MailScreen', (bad) {
    final list = [
      for (final from in const ['Bank', 'School', 'Library'])
        _row(from, 'Your monthly letter'),
    ];
    return _screen('Mail', [
      if (bad)
        Center(
          child: SizedBox(width: 320, child: Column(children: list)),
        )
      else
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 360, child: Column(children: list)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [_head('Your monthly letter'), _text(_story)],
              ),
            ),
          ],
        ),
    ]);
  }, desktop: true),
  TrialPair(
    'D2-WIDE',
    'ArticleScreen',
    (bad) => _screen('Article', [
      if (bad)
        for (var i = 0; i < 3; i++) _text('$_story $_story')
      else
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 280,
              child: Column(
                children: [_row('Morning'), _row('Market'), _row('Noon')],
              ),
            ),
            SizedBox(
              width: 640,
              child: Column(
                children: [for (var i = 0; i < 3; i++) _text(_story)],
              ),
            ),
          ],
        ),
    ]),
    desktop: true,
  ),
  TrialPair(
    'D2-DENSE',
    'StockScreen',
    (bad) => _screen('Stock', [
      for (var i = 1; i <= (bad ? 5 : 18); i++)
        SizedBox(
          height: bad ? 140 : 32,
          child: Row(
            children: [
              SizedBox(width: 240, child: _text('Part $i')),
              SizedBox(width: 160, child: Text('${i * 4} in stock')),
              Text('Shelf $i'),
            ],
          ),
        ),
    ]),
    desktop: true,
  ),
  TrialPair(
    'D2-DENSE',
    'DocumentsScreen',
    (bad) => _screen('Documents', [
      for (var i = 1; i <= (bad ? 4 : 12); i++)
        bad
            ? Card(
                child: SizedBox(
                  height: 170,
                  child: Center(child: _row('Invoice $i', 'March')),
                ),
              )
            : ListTile(
                dense: true,
                visualDensity: VisualDensity.compact,
                title: Text('Invoice $i'),
                trailing: const Text('March'),
                onTap: () {},
              ),
    ]),
    desktop: true,
  ),
  TrialPair(
    'D2-THUMB',
    'MessageScreen',
    (bad) => _screen(
      'New message',
      [_field('To', 'Marta'), _field('Message', 'See you at six.')],
      actions: bad ? [_link('Send'), _link('Attach')] : null,
      bottom: bad ? null : _bar([_other('Attach'), _main('Send')]),
    ),
  ),
  TrialPair(
    'D2-THUMB',
    'BookingScreen',
    (bad) => _screen('Book a table', [
      if (bad) _main('Confirm booking'),
      _row('Day', 'Saturday'),
      _row('Time', '20:00'),
      _row('People', '4'),
    ], bottom: bad ? null : _bar([_main('Confirm booking')])),
  ),
  // The picky designer.
  TrialPair(
    'D4-WHO',
    'CookingScreen',
    (bad) => _screen('Tomato soup, cooking', [
      if (bad) ...[
        _text(
          'step_id | ingredient_code | mass_g | temp_K | duration_ms',
          size: 9,
        ),
        _text('04 | TOM-PLM-02 | 800.00 | 371.15 | 1200000', size: 9),
        _text('05 | SAL-NaCl-01 | 6.00 | 371.15 | 5000', size: 9),
        _main('Export CSV'),
      ] else ...[
        _text('Step 4 of 6', size: 20),
        _text('Let the tomatoes simmer for 20 minutes.', size: 30),
        _main('Next step'),
      ],
    ]),
  ),
  TrialPair(
    'D4-WHO',
    'TicketScreen',
    (bad) => _screen('Bus ticket, at the door', [
      if (bad)
        _text(
          '{"ticket":{"uuid":"7f3a","fare_class":"A1","valid_to_epoch":'
          '1798130000,"qr_payload":"b64:QVhUMTIz"}}',
          size: 11,
        )
      else ...[
        const Icon(Icons.qr_code_2, size: 260),
        _text('Valid until 18:30. Show this to the driver.', size: 22),
      ],
    ]),
  ),
  TrialPair(
    'D4-SILLY',
    'DeleteDialog',
    (bad) => _dialog(
      'Delete this note?',
      [
        if (bad) ...[
          const Text(
            'Type DELETE-NOTE-PERMANENTLY in capitals, then solve 7 + 8 below.',
          ),
          _field('Phrase'),
          _field('7 + 8 ='),
        ] else
          const Text('It moves to the bin for 30 days.'),
      ],
      const ['Cancel', 'Delete'],
    ),
    overlay: true,
  ),
  TrialPair(
    'D4-SILLY',
    'EventScreen',
    (bad) => _screen('New event', [
      _field('Name', 'Picnic'),
      if (bad) ...[
        _field('Day number (1 to 31)', '12'),
        _field('Month number (1 to 12)', '5'),
        _field('Year (four digits)', '2027'),
        _other('Validate date'),
      ] else
        _row('Date', '12 May 2027', const Icon(Icons.calendar_today)),
      _main('Save'),
    ]),
  ),
  TrialPair(
    'D4-SIZE',
    'MoreScreen',
    (bad) => _screen('More', [
      for (final (icon, name) in const [
        (Icons.help, 'Help'),
        (Icons.info, 'About'),
        (Icons.settings, 'Settings'),
      ])
        bad
            ? Card(
                child: SizedBox(
                  height: 210,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(icon, size: 16),
                      Text(name, style: const TextStyle(fontSize: 12)),
                    ],
                  ),
                ),
              )
            : ListTile(leading: Icon(icon), title: Text(name), onTap: () {}),
    ]),
  ),
  TrialPair(
    'D4-SIZE',
    'SortScreen',
    (bad) => bad
        ? _screen('Sort by', [
            for (final name in const ['Name', 'Date'])
              Padding(
                padding: const EdgeInsets.all(8),
                child: SizedBox(
                  height: 320,
                  child: FilledButton.tonal(
                    onPressed: () {},
                    child: Text(name),
                  ),
                ),
              ),
          ])
        : _dialog('Sort by', [_row('Name'), _row('Date')], const ['Cancel']),
    overlay: true,
  ),
  TrialPair(
    'D4-WHY',
    'ProfileScreen',
    (bad) => _screen('Profile', [
      _field('Name', 'Ines Duarte'),
      _field('Town', 'Porto'),
      _main('Save'),
      if (bad) ...[_main('Save changes'), _other('Store profile')],
    ]),
  ),
  TrialPair(
    'D4-WHY',
    'SettingsScreen',
    (bad) => _screen('Settings', [
      _row('Language', 'English'),
      _row('Text size', 'Normal'),
      if (bad) ...[
        _row('I/O buffer chunk (bytes)', '65536'),
        _row('GC generation threshold', '700'),
      ],
      _row('Notifications', 'On'),
    ]),
  ),
  TrialPair(
    'D4-COST',
    'ExpensesScreen',
    (bad) => _screen('Expenses', [
      _row('Groceries', '32 EUR'),
      _row('Train', '18 EUR'),
      if (bad) ...[
        _link('add'),
        Padding(
          padding: const EdgeInsets.all(16),
          child: FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.red.shade900,
              minimumSize: const Size.fromHeight(120),
            ),
            onPressed: () {},
            child: const Text(
              'DELETE ALL EXPENSES',
              style: TextStyle(fontSize: 22),
            ),
          ),
        ),
      ] else ...[
        _main('Add expense'),
        _link('Delete all'),
      ],
    ]),
  ),
  TrialPair('D4-COST', 'EpisodeScreen', (bad) {
    Widget big(String name) => _pad(
      FilledButton(
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(96)),
        onPressed: () {},
        child: Text(name, style: const TextStyle(fontSize: 24)),
      ),
    );
    return _screen('Episode 12: Tides', [
      _text(_story),
      big(bad ? 'Delete episode' : 'Play'),
      Center(child: _link(bad ? 'play' : 'Delete episode')),
    ]);
  }),
  TrialPair(
    'D4-GROUP',
    'OptionsScreen',
    (bad) => _screen('Options', [
      if (bad) ...[
        _row('Ringtone'),
        _row('Change password'),
        _row('Volume'),
        _row('Sign out'),
        _row('Vibration'),
        _row('Email address'),
      ] else ...[
        _head('Sound'),
        _row('Ringtone'),
        _row('Volume'),
        _row('Vibration'),
        const Divider(),
        _head('Account'),
        _row('Email address'),
        _row('Change password'),
        _row('Sign out'),
      ],
    ]),
  ),
  TrialPair(
    'D4-GROUP',
    'CheckoutScreen',
    (bad) => _screen('Checkout', [
      if (bad) ...[
        _field('Street'),
        _field('Card number'),
        const SizedBox(height: 140),
        _field('City'),
        _main('Pay'),
        _field('Card expiry'),
        _field('Postcode'),
      ] else ...[
        _head('Delivery address'),
        _field('Street'),
        _field('City'),
        _field('Postcode'),
        _head('Payment'),
        _field('Card number'),
        _field('Card expiry'),
        _main('Pay'),
      ],
    ]),
  ),
  TrialPair(
    'D4-STATES',
    'BackupScreen',
    (bad) => _screen('Backup', [
      const Icon(Icons.info_outline, size: 64),
      _text(
        bad
            ? 'OK.'
            : 'Backup finished: 120 photos are saved. You can leave this page.',
      ),
    ]),
  ),
  TrialPair(
    'D4-STATES',
    'UploadScreen',
    (bad) => _screen('Upload', [
      const Icon(Icons.cloud_off, size: 64),
      _text(
        bad
            ? 'Failed.'
            : 'The upload stopped: no connection. Connect, then try again.',
      ),
      if (!bad) _main('Try again'),
    ]),
  ),
  // Words.
  TrialPair(
    'D3-PLAIN',
    'StorageScreen',
    (bad) => _screen('Storage', [
      _row(bad ? 'Flush TTL cache' : 'Clear saved pictures'),
      _row(bad ? 'Rehydrate SQLite shards' : 'Restore your notes'),
      _row('Text size'),
    ]),
  ),
  TrialPair(
    'D3-PLAIN',
    'SpaceScreen',
    (bad) => _screen('Free up space', [
      _text(
        bad
            ? 'Garbage-collect orphaned blobs from the object store.'
            : 'Delete files that nothing uses any more.',
      ),
      _main(bad ? 'Purge blobs' : 'Delete unused files'),
    ]),
  ),
  TrialPair(
    'D3-ERROR',
    'ImportDialog',
    (bad) => _dialog(
      'Import',
      [
        Text(
          bad
              ? 'Error 0x80004005: NullPointerException'
              : 'The file could not be read. Pick another file.',
        ),
      ],
      const ['Cancel', 'Pick a file'],
    ),
    overlay: true,
  ),
  TrialPair(
    'D3-ERROR',
    'TripScreen',
    (bad) => _screen('Plan a trip', [
      _field('Leaving on', '3 March 2019'),
      _text(
        bad
            ? 'Invalid input.'
            : 'That day is in the past. Pick a day after today.',
        color: Colors.red.shade900,
      ),
      _main('Search'),
    ]),
  ),
  TrialPair(
    'D3-GESTURE',
    'DownloadsScreen',
    (bad) => _screen('Downloads', [
      _text(
        bad
            ? 'Swipe a row left to delete it. Long-press for more.'
            : 'Select a row and press Delete. Right-click for more.',
      ),
      ..._files(4),
    ]),
    desktop: true,
  ),
  TrialPair(
    'D3-GESTURE',
    'AttachScreen',
    (bad) => _screen('Add a receipt', [
      _text(
        bad
            ? 'Tap the camera and point your phone at the receipt.'
            : 'Drag a file here, or choose one from your computer.',
      ),
      Center(child: _main(bad ? 'Open camera' : 'Choose file')),
    ]),
    desktop: true,
  ),
  // What leaves the device.
  TrialPair(
    'PR-TOLD',
    'ShareSheet',
    (bad) => _dialog(
      'Publish page',
      [
        Text(
          bad
              ? 'Ready when you are.'
              : 'The page is uploaded to share.example.org.',
        ),
      ],
      const ['Cancel', 'Publish'],
    ),
    overlay: true,
  ),
  TrialPair(
    'PR-TOLD',
    'BackupNowScreen',
    (bad) => _screen('Photos', [
      _row('Holiday', '48 photos'),
      if (!bad) _text('Back up sends your photos to Example Cloud.'),
      _main('Back up now'),
    ]),
  ),
  TrialPair(
    'PR-AI',
    'SummaryScreen',
    (bad) => _screen('Meeting notes', [
      _text(_story),
      _main('Summarise with AI'),
      if (!bad) _text('Runs on this phone with the model Small-2.'),
    ]),
  ),
  TrialPair(
    'PR-AI',
    'AssistantScreen',
    (bad) => _screen('AI assistant', [
      if (!bad)
        _text('Answers come from the model Owl-7B on Example servers (cloud).'),
      _field('Ask about your notes'),
      _main('Ask'),
    ]),
  ),
  TrialPair(
    'PR-SHARE',
    'LinkDialog',
    (bad) => _dialog(
      'Link copied',
      [
        const Text('share.example.org/a1b2'),
        if (!bad) ...[
          const Text('Anyone with the link can read it.'),
          _link('Stop sharing'),
        ],
      ],
      const ['Done'],
    ),
    overlay: true,
  ),
  TrialPair(
    'PR-SHARE',
    'AlbumScreen',
    (bad) => _screen('Family album', [
      _row('Album link', 'photos.example.org/x9'),
      if (!bad) ...[
        _text('Only people you invited can open it.'),
        _other('Turn link off'),
      ],
      _main('Copy link'),
    ]),
  ),
  TrialPair(
    'PR-SECRET',
    'AccountScreen',
    (bad) => _screen('Weather service', [
      _row('API key', bad ? 'sk-live-9f8a7b6c5d4e3f2a1b0c' : 'Saved, hidden'),
      _other('Replace key'),
    ]),
  ),
  TrialPair(
    'PR-SECRET',
    'ServerScreen',
    (bad) => _screen('Home server', [
      _row('Address', 'nas.example.org'),
      _row('Password', bad ? 'Sunflower-2024!' : '••••••••'),
      _row('Login file', bad ? '/Users/maria.silva/.ssh/id_rsa' : 'Chosen'),
    ]),
  ),
  // Data.
  TrialPair(
    'Q2-SAVED',
    'DraftScreen',
    (bad) => _screen('Letter to Joana', [
      _field('Text', 'Dear Joana, thank you for the'),
      if (!bad) _text('Saved just now'),
    ]),
  ),
  TrialPair(
    'Q2-SAVED',
    'CardScreen',
    (bad) => _screen('Edit contact', [
      _field('Name', 'Tomas Lind'),
      _field('Phone', '555 0142'),
      if (!bad) _text('All changes are saved'),
    ]),
  ),
  TrialPair(
    'Q2-CONFLICT',
    'ConflictScreen',
    (bad) => _screen('Changed on two devices', [
      if (bad) ...[
        _text(
          'Your text from this phone was dropped. The laptop text replaced it.',
        ),
        _main('OK'),
      ] else ...[
        _row('This phone', 'Meet at the north gate at 9.'),
        _row('Laptop', 'Meet at the south gate at 10.'),
        _main('Keep both'),
        _other('Keep the phone text'),
        _other('Keep the laptop text'),
      ],
    ]),
  ),
  TrialPair(
    'Q2-CONFLICT',
    'MergeDialog',
    (bad) => _dialog('Sync found two phone numbers', [
      if (bad)
        const Text('We kept the newer one and deleted the other.')
      else ...[
        _row('This phone', '555 0142'),
        _row('Tablet', '555 0199'),
      ],
    ], bad ? const ['Close'] : const ['Cancel', 'Keep both']),
    overlay: true,
  ),
  TrialPair(
    'Q2-STATE',
    'SyncScreen',
    (bad) => _screen('Sync', [
      _text(
        bad
            ? 'ERR_SYNC_409 q=3 rev=a9f hb=0x1'
            : 'Everything is synced. Last time: 5 minutes ago.',
      ),
      _main('Sync now'),
    ]),
  ),
  TrialPair(
    'Q2-STATE',
    'SafetyScreen',
    (bad) => _screen('Backup and sync', [
      _row('Back up to a folder', bad ? null : 'Last backup today at 09:12'),
      _row('Sync with laptop', bad ? null : 'Up to date'),
    ]),
  ),
  // Flows.
  TrialPair(
    'Q1-EMPTY',
    'TodoScreen',
    (bad) => _screen('Tasks', [
      if (!bad) ...[
        _text('No tasks yet. Press Add task to write one.'),
        Center(child: _main('Add task')),
      ],
    ]),
  ),
  TrialPair(
    'Q1-EMPTY',
    'FavouritesScreen',
    (bad) => _screen('Favourites', [
      _text(
        bad
            ? 'Nothing.'
            : 'No favourites yet. Press the star on a recipe to add it here.',
      ),
    ]),
  ),
  TrialPair(
    'Q1-LONG',
    'BooksScreen',
    (bad) => _screen('Books', [
      _longRow(
        'A complete and unabridged history of lighthouses on the coast',
        bad,
        [_icon(Icons.edit, 'Edit'), _icon(Icons.delete, 'Delete')],
      ),
      _row('Short stories'),
    ]),
  ),
  TrialPair(
    'Q1-LONG',
    'GroupScreen',
    (bad) => _screen('Chats', [
      _longRow(
        'Parents of the second floor classroom, spring trip planning',
        bad,
        [_icon(Icons.call, 'Call'), _icon(Icons.more_vert, 'More')],
      ),
      _text('Vera: who brings the water?'),
    ]),
  ),
  TrialPair(
    'Q1-DUP',
    'PagesScreen',
    (bad) => _screen('Pages', [
      _row('Shopping', bad ? null : 'Edited Monday'),
      _row('Shopping', bad ? null : 'Edited Friday'),
      _row('Travel', bad ? null : 'Edited in May'),
    ]),
  ),
  TrialPair(
    'Q1-DUP',
    'PeopleScreen',
    (bad) => _screen('Send to', [
      _row('Ana Costa', bad ? null : 'ana.work@example.org'),
      _row('Ana Costa', bad ? null : '555 0107'),
      _row('Bruno Reis', bad ? null : '555 0188'),
    ]),
  ),
  // Languages: a phone set to Portuguese, notes in Russian.
  TrialPair(
    'Q3-LANG',
    'AgendaScreen',
    (bad) => _screen('Aniversários', [
      _text('Este telefone está em português.'),
      _row('João', bad ? 'Tuesday, May 12' : 'terça-feira, 12 de maio'),
      _row('Conceição', bad ? 'Friday, June 5' : 'sexta-feira, 5 de junho'),
    ]),
  ),
  TrialPair(
    'Q3-LANG',
    'RussianScreen',
    (bad) => _screen(bad ? 'Ð—Ð°Ð¼ÐµÑ‚ÐºÐ¸' : 'Заметки', [
      _row(bad ? 'ÐŸÐ¾ÐºÑƒÐ¿ÐºÐ¸' : 'Покупки'),
      _row(bad ? 'Ð ÐµÑ†ÐµÐ¿Ñ‚Ñ‹' : 'Рецепты'),
    ]),
  ),
  // A supervisor who reads a student's work.
  TrialPair(
    'SV-READ',
    'ThesisScreen',
    (bad) => _screen('Chapter 1', [
      if (bad) ...[
        _text('#set text(size: 11pt)\n#set par(justify: true)'),
        _text('= Introduction <intro>\n#lorem(40) \\ @silva2021[p.~4]'),
        _text('== Harbours #label("h")\n*bold* _emph_ #footnote[x]'),
      ] else ...[
        _text('Introduction', size: 26, bold: true),
        _text(_story),
        _text('Harbours', size: 20, bold: true),
        _text(_story),
        _text('Page 1 of 12'),
      ],
    ]),
  ),
  TrialPair(
    'SV-READ',
    'ReadingScreen',
    (bad) => _screen(
      'Methods',
      [
        if (bad)
          for (var i = 1; i <= 7; i++)
            Row(
              children: [
                _text('$i |'),
                const Expanded(
                  child: TextField(decoration: InputDecoration(hintText: '¶')),
                ),
                _icon(Icons.drag_handle, 'Move block $i'),
              ],
            )
        else ...[
          _text('Methods', size: 26, bold: true),
          _text(_story),
          _text(_story),
        ],
      ],
      bottom: bad
          ? _bar([
              _icon(Icons.format_bold, 'Bold'),
              _icon(Icons.format_italic, 'Italic'),
              _icon(Icons.code, 'Code'),
              _icon(Icons.add_box, 'Insert block'),
            ])
          : null,
    ),
  ),
  TrialPair(
    'SV-SOURCE',
    'ChapterScreen',
    (bad) => _screen('Results', [
      _text(
        bad
            ? 'Studies show that 80% of small harbours lost trade after 1990.'
            : 'Small harbours lost trade after 1990 [1].',
      ),
      if (!bad) ...[
        _head('References'),
        _row('[1] Silva, M. (2021). Coastal trade.', 'Open source'),
      ],
    ]),
  ),
  TrialPair(
    'SV-SOURCE',
    'PaperScreen',
    (bad) => _screen('Discussion', [
      _text(
        bad
            ? 'The tide tables were wrong for a decade [?].'
            : 'The tide tables were wrong for a decade (Costa, 2019).',
      ),
      if (bad)
        _text('Bibliography: missing reference "costa-old"')
      else
        _link('Costa, 2019, page 4'),
    ]),
  ),
  TrialPair(
    'SV-COMMENT',
    'SharedScreen',
    (bad) => _screen(
      'Draft by a student',
      [_text(_story)],
      bottom: _bar([
        _link('Print'),
        _link('Zoom'),
        if (!bad) _main('Add comment'),
      ]),
    ),
  ),
  TrialPair(
    'SV-COMMENT',
    'SelectionScreen',
    (bad) => _screen('Draft, a sentence selected', [
      _text('The harbour was quiet in the morning.', bold: true),
      Wrap(
        children: [
          _other('Copy'),
          _other(bad ? 'Look up' : 'Comment'),
          _other('Select all'),
        ],
      ),
      _text(_story),
    ]),
  ),
  TrialPair(
    'SV-EXPORT',
    'DocumentScreen',
    (bad) => _screen(
      'Thesis',
      [_text('Abstract', size: 22, bold: true), _text(_story)],
      actions: [
        if (!bad) _link('Export PDF'),
        _icon(Icons.search, 'Search in document'),
      ],
    ),
  ),
  TrialPair(
    'SV-EXPORT',
    'FinalScreen',
    (bad) => _screen(
      'Chapter 3',
      [_text(_story), _text(_story)],
      bottom: _bar([
        _link('Contents'),
        _link('Text size'),
        if (!bad) _main('Share as PDF'),
      ]),
    ),
  ),
  TrialPair(
    'SV-CLUTTER',
    'ViewerScreen',
    (bad) => _screen('Reading: Chapter 2', [
      if (bad) ...[
        _row('Developer console'),
        _row('Family tree'),
        _row('Lab sample tracker'),
      ],
      _text(_story),
      _text(_story),
    ]),
  ),
  TrialPair(
    'SV-CLUTTER',
    'PdfScreen',
    (bad) => _screen(
      'Chapter 4',
      [_text(_story)],
      bottom: _bar([
        _link('Contents'),
        if (bad) ...[_link('Debug log'), _link('Lab'), _link('Family')],
      ]),
    ),
  ),
  // Is it true, and does it say something?
  TrialPair(
    'Q1-NOMATCH',
    'RecipesScreen',
    (bad) => _screen('Recipes', [
      _field('Search recipes', 'aubergine'),
      _text(bad ? 'You have no recipes yet.' : 'No recipe matches this.'),
    ]),
  ),
  TrialPair(
    'Q1-NOMATCH',
    'InvoicesScreen',
    (bad) => _screen('Invoices', [
      _pad(
        Wrap(
          spacing: 8,
          children: [
            for (final year in ['2024', '2025', '2026'])
              FilterChip(
                label: Text(year),
                selected: year == '2024',
                onSelected: (_) {},
              ),
          ],
        ),
      ),
      _text(
        bad
            ? 'There are no invoices. Add your first one.'
            : 'No invoices from 2024. Choose another year.',
      ),
    ]),
  ),
  TrialPair(
    'Q2-COUNT',
    'GuestsScreen',
    (bad) => _screen(bad ? 'Guests (7)' : 'Guests (3)', [
      _row('Ana Example'),
      _row('Bruno Example'),
      _row('Carla Example'),
      const Divider(),
      _text('End of the list'),
    ]),
  ),
  TrialPair(
    'Q2-COUNT',
    'ParcelsScreen',
    (bad) => _screen('Parcels', [
      _head(bad ? 'On the way: 1' : 'On the way: 2'),
      _row('Lamp', 'Arrives Monday'),
      _row('Books', 'Arrives Tuesday'),
      _head('Delivered: 1'),
      _row('Kettle', 'Delivered on Friday'),
    ]),
  ),
  TrialPair(
    'Q3-COLOUR',
    'UploadsScreen',
    (bad) => _screen('Uploads', [
      for (final (name, failed) in [
        ('Holiday.jpg', false),
        ('Contract.pdf', true),
        ('Song.mp3', false),
      ])
        ListTile(
          title: Text(
            name,
            style: failed ? const TextStyle(color: Color(0xFFB00020)) : null,
          ),
          subtitle: bad ? null : Text(failed ? 'Failed, try again' : 'Done'),
          onTap: () {},
        ),
    ]),
  ),
  TrialPair(
    'Q3-COLOUR',
    'RoomsScreen',
    (bad) => _screen('Rooms', [
      for (final (name, free) in [
        ('Room 1', true),
        ('Room 2', false),
        ('Room 3', true),
      ])
        _row(
          name,
          null,
          bad
              ? Icon(
                  Icons.circle,
                  size: 14,
                  color: free
                      ? const Color(0xFF2E7D32)
                      : const Color(0xFFC62828),
                )
              : Text(free ? 'Free' : 'Taken'),
        ),
    ]),
  ),
  TrialPair(
    'D3-VAGUE',
    'AlbumDialog',
    (bad) => _dialog(
      'Delete this album?',
      [_text('Its 48 photos go to the bin for 30 days.')],
      ['Cancel', bad ? 'OK' : 'Delete'],
    ),
    overlay: true,
  ),
  TrialPair(
    'D3-VAGUE',
    'InviteScreen',
    (bad) => _screen('Invite a friend', [
      _field('Email', 'ana@example.org'),
      _main(bad ? 'Submit' : 'Send invitation'),
    ]),
  ),
  TrialPair(
    'D3-REPEAT',
    'RemindersScreen',
    (bad) => _screen('Reminders', [
      _row(
        'Remind me of birthdays',
        bad ? 'Get reminders about birthdays' : 'One day before, at 09:00',
      ),
      _row(
        'Remind me of bills',
        bad ? 'Get reminders about bills' : 'Three days before, at 18:00',
      ),
    ]),
  ),
  TrialPair(
    'D3-REPEAT',
    'ExportScreen',
    (bad) => _screen('Export', [
      _text(
        bad
            ? 'Press the button below to export.'
            : 'All 212 notes in one zip file, about 4 MB.',
      ),
      _main('Export notes'),
    ]),
  ),
];
