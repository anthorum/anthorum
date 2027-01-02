import 'package:anthorum/page_versions.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/widgets/page_versions_page.dart';
import 'package:intl/intl.dart';

/// Midnight [days] days ago.
DateTime versionDay(int days) {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day - days);
}

String timeOf(PageVersion version) =>
    DateFormat('HH:mm').format(version.at.toLocal());

const _top = '= Garden plan\nWhat to plant this spring, bed by bed.\n== Beds\n';
const _herbs = '- Herbs near the kitchen door\n';
const _care = '== Care\nMulch in April. Check the frost dates first.\n';
const _gone = '- Tomatoes by the south wall\n- Beans along the fence\n';
const _seeds = '- Order seeds before February\n';
const _water = 'Water early, before nine.\n';

const gardenNow = '$_top$_herbs$_seeds$_care';

/// The made-up page of the frames, newest version first.
List<PageVersion> gardenVersions() {
  PageVersion version(
    int days,
    int hour,
    int minute,
    String body,
    String? before, {
    bool split = false,
  }) => PageVersion(
    at: versionDay(days).add(Duration(hours: hour, minutes: minute)).toUtc(),
    body: body,
    before: before,
    split: split,
  );
  const first = '= Garden plan\n';
  const second = '${_top}Dig in March.\n$_herbs$_care';
  const old = '$_top$_gone$_herbs$_care$_water';
  const later = '$_top$_gone$_herbs$_seeds$_care$_water';
  return [
    version(0, 14, 20, gardenNow, later),
    version(0, 9, 5, later, old),
    version(5, 18, 40, old, second),
    version(5, 18, 32, '$second- Mint in a pot\n', second, split: true),
    version(7, 11, 15, second, '$first== Care\n'),
    version(7, 10, 50, first, null),
  ];
}

PageVersionsPage gardenVersionsPage() => PageVersionsPage(
  title: 'Garden plan',
  now: gardenNow,
  load: () async => gardenVersions(),
  reader: (body) => AnthorumReadView(source: body),
);

PageVersionPage gardenVersionPage() => PageVersionPage(
  title: 'Garden plan',
  version: gardenVersions()[2],
  now: gardenNow,
  reader: (body) => AnthorumReadView(source: body),
);

/// A version with one word that changed since and one line that moved.
PageVersionPage gardenWordsPage() => PageVersionPage(
  title: 'Garden plan',
  version: PageVersion(
    at: gardenVersions()[2].at,
    body: '$_top$_seeds$_herbs$_care',
  ),
  now: gardenNow.replaceFirst('April', 'May'),
  reader: (body) => AnthorumReadView(source: body),
);
