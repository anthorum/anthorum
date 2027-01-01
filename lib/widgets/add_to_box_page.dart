// Feature: vaults
// Surface: moreShare
/// The one Add page of a box: a device of mine or a person, and whether they
/// edit or read. It only asks; what a tap does is the caller's.
library;

import 'package:anthorum_core/anthorum_core.dart' show GroupMember, GroupRole;
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/app_section.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import 'package:anthorum_ui/ds/constants.dart';

import '../p2p/sync_overview.dart';

/// Someone who is in another box of mine: one tap adds them to this one.
class KnownPerson {
  const KnownPerson({required this.member, this.nodeIds = const []});

  final GroupMember member;

  /// Their devices paired with this one, which can be offered the box.
  final List<String> nodeIds;
}

/// What the Add page of one box offers.
class AddChoices {
  const AddChoices({
    required this.name,
    required this.where,
    this.devices = const [],
    this.people = const [],
    this.keeper,
    this.fromShare = false,
    this.roles = true,
  });

  final String name;

  /// Where the box is now, in a line.
  final String where;

  /// My paired devices that do not have it.
  final List<OverviewDevice> devices;
  final List<KnownPerson> people;

  /// Whoever keeps a box that is only read here ('' when not known): then
  /// only a device of mine can be added.
  final String? keeper;

  /// A copy someone else sends: only they can add a device.
  final bool fromShare;

  /// This device may say who edits: the box is mine, or not shared yet.
  final bool roles;
}

// Frame: add_to_box_page
class AddToBoxPage extends StatefulWidget {
  const AddToBoxPage({
    super.key,
    required this.choices,
    required this.onDevice,
    required this.onNewDevice,
    required this.onPerson,
    required this.onNewPerson,
  });

  final AddChoices choices;
  final void Function(OverviewDevice device) onDevice;
  final VoidCallback onNewDevice;
  final void Function(KnownPerson person, GroupRole role) onPerson;
  final void Function(GroupRole role) onNewPerson;

  @override
  State<AddToBoxPage> createState() => _AddToBoxPageState();
}

class _AddToBoxPageState extends State<AddToBoxPage> {
  var _role = GroupRole.edit;

  Widget _line(String text) => Padding(
    padding: const EdgeInsets.symmetric(
      horizontal: kSpace16,
      vertical: kSpace8,
    ),
    child: Text(text, style: Theme.of(context).textTheme.bodyMedium),
  );

  @override
  Widget build(BuildContext context) {
    final choices = widget.choices;
    final keeper = choices.keeper;
    return Scaffold(
      appBar: AppBar(title: Text(choices.name)),
      body: ListView(
        padding: const EdgeInsets.only(bottom: kSpace16),
        children: [
          _line(choices.where),
          if (choices.fromShare)
            _line(
              'Ask ${keeper == null || keeper.isEmpty ? 'who keeps it' : keeper}'
              ' to add your device.',
            )
          else ...[
            const AppSectionHeader(title: 'A device of mine'),
            for (final device in choices.devices)
              AppTile(
                flat: true,
                icon: Icons.devices_outlined,
                title: device.name,
                subtitle: 'Offer it the box',
                onTap: () => widget.onDevice(device),
              ),
            AppTile(
              flat: true,
              icon: Icons.qr_code,
              title: 'A new device',
              subtitle: 'Show a code, scan it there',
              onTap: widget.onNewDevice,
            ),
          ],
          if (keeper == null) ...[
            const AppSectionHeader(title: 'A person'),
            for (final person in choices.people)
              AppTile(
                flat: true,
                icon: Icons.person_outline,
                title: person.member.name,
                subtitle: person.nodeIds.isEmpty
                    ? 'Send them a file'
                    : 'Offer the box to their device',
                onTap: () => widget.onPerson(person, _role),
              ),
            AppTile(
              flat: true,
              icon: Icons.person_add_outlined,
              title: 'Someone new',
              subtitle: 'Send a code or a file',
              onTap: () => widget.onNewPerson(_role),
            ),
            if (choices.roles) ...[
              const AppSectionHeader(title: 'What they can do'),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: kSpace16),
                child: SegmentedButton<GroupRole>(
                  segments: const [
                    ButtonSegment(
                      value: GroupRole.edit,
                      label: Text('Can edit'),
                    ),
                    ButtonSegment(
                      value: GroupRole.read,
                      label: Text('Reads only'),
                    ),
                  ],
                  selected: {_role},
                  onSelectionChanged: (chosen) =>
                      setState(() => _role = chosen.single),
                ),
              ),
            ],
            const SizedBox(height: kSpace8),
            _line(
              'The box stays the same box. It is shared from the moment '
              'someone else has it, and yours alone again when the last '
              'person leaves.',
            ),
          ],
        ],
      ),
    );
  }
}
