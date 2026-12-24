import 'package:material_ui/material_ui.dart';

/// App-owned icon vocabulary. Actions use outlined glyphs where available;
/// overflow, close and warning follow the design-system decisions.
///
/// Map (meaning -> Material Icons glyph):
/// edit -> edit_outlined
/// settings -> settings_outlined
/// overflow -> more_horiz
/// overflowVertical -> more_vert
/// close -> close
/// warning -> warning_amber_rounded
/// daily -> event_note_outlined
/// today -> today_outlined
/// screenshot -> screenshot_outlined
/// library -> library_books_outlined
/// read -> auto_stories_outlined
/// citation -> menu_book_outlined
/// folder -> folder_outlined
/// folderOpen -> folder_open_outlined
/// folderAdd -> create_new_folder_outlined
/// storageUnavailable -> folder_off_outlined
/// calendarDate -> calendar_month_outlined
/// calendarEvent -> event_outlined
/// calendars -> calendar_view_month_outlined
/// calendarOut -> file_upload_outlined
/// schedule -> schedule_outlined
/// queued -> hourglass_empty
/// agenda -> checklist_outlined
/// link -> link_outlined
/// backlinks -> schema_outlined
/// graph -> account_tree_outlined
/// sync -> sync_outlined
/// syncOk -> cloud_done_outlined
/// syncOff -> cloud_off_outlined
/// savedHere -> offline_pin_outlined
/// syncBusy -> autorenew
/// syncPaused -> sync_problem_outlined
/// syncReady -> cloud_sync_outlined
/// syncManaged -> devices_outlined
/// cloud -> cloud_outlined
/// scan -> document_scanner_outlined
/// photoImport -> add_photo_alternate_outlined
/// viewFilter -> contrast
/// skip -> block
/// flashcards -> style_outlined
///
/// Dates, events and calendar settings are distinct, as are daily notes and
/// editing. Sync states distinguish missing setup, unavailable storage, paused
/// work and system-managed sync. Material widgets keep their built-in icons.
class AppIcons {
  const AppIcons._();

  static const IconData edit = Icons.edit_outlined;
  static const IconData settings = Icons.settings_outlined;
  static const IconData overflow = Icons.more_horiz;
  static const IconData overflowVertical = Icons.more_vert;
  static const IconData close = Icons.close;
  static const IconData accept = Icons.check;
  static const IconData delete = Icons.delete_outline;
  static const IconData expand = Icons.unfold_more;
  static const IconData collapse = Icons.unfold_less;
  static const IconData warning = Icons.warning_amber_rounded;
  static const IconData daily = Icons.event_note_outlined;
  static const IconData today = Icons.today_outlined;
  static const IconData screenshot = Icons.screenshot_outlined;
  static const IconData library = Icons.library_books_outlined;
  static const IconData read = Icons.auto_stories_outlined;
  static const IconData citation = Icons.menu_book_outlined;
  static const IconData table = Icons.table_chart_outlined;
  static const IconData lab = Icons.science_outlined;
  static const IconData folder = Icons.folder_outlined;
  static const IconData folderOpen = Icons.folder_open_outlined;
  static const IconData folderAdd = Icons.create_new_folder_outlined;
  static const IconData storageUnavailable = Icons.folder_off_outlined;
  static const IconData calendarDate = Icons.calendar_month_outlined;
  static const IconData calendarEvent = Icons.event_outlined;
  static const IconData calendars = Icons.calendar_view_month_outlined;
  static const IconData calendarOut = Icons.file_upload_outlined;
  static const IconData schedule = Icons.schedule_outlined;
  static const IconData queued = Icons.hourglass_empty;
  static const IconData agenda = Icons.checklist_outlined;
  static const IconData link = Icons.link_outlined;
  static const IconData backlinks = Icons.schema_outlined;
  static const IconData graph = Icons.account_tree_outlined;
  static const IconData sync = Icons.sync_outlined;
  static const IconData syncOk = Icons.cloud_done_outlined;
  static const IconData syncOff = Icons.cloud_off_outlined;

  /// The header's sync state when no sync is set up: the notes are safe on
  /// this device, not broken (a struck-out cloud read as an error to the
  /// persona roles, 2026-12-16).
  static const IconData savedHere = Icons.offline_pin_outlined;
  static const IconData syncBusy = Icons.autorenew;
  static const IconData syncPaused = Icons.sync_problem_outlined;
  static const IconData syncReady = Icons.cloud_sync_outlined;
  static const IconData syncManaged = Icons.devices_outlined;
  static const IconData cloud = Icons.cloud_outlined;
  static const IconData scan = Icons.document_scanner_outlined;
  static const IconData photoImport = Icons.add_photo_alternate_outlined;
  static const IconData viewFilter = Icons.contrast;
  static const IconData skip = Icons.block;
  static const IconData checkNext = Icons.fact_check_outlined;
  static const IconData layoutSideBySide = Icons.view_sidebar_outlined;
  static const IconData layoutStacked = Icons.splitscreen;
  static const IconData viewFit = Icons.fit_screen_outlined;
  static const IconData rotate = Icons.rotate_90_degrees_cw_outlined;
  static const IconData pin = Icons.push_pin_outlined;
  static const IconData pinned = Icons.push_pin;
  static const IconData newsDesk = Icons.newspaper_outlined;
  static const IconData family = Icons.family_restroom_outlined;
  static const IconData research = Icons.menu_book_outlined;
  static const IconData flashcards = Icons.style_outlined;
  static const IconData web = Icons.language_outlined;
  static const IconData books = Icons.auto_stories_outlined;
  static const IconData highlights = Icons.format_quote_outlined;
  static const IconData aiHelpers = Icons.auto_awesome_outlined;
  static const IconData developer = Icons.code;
  static const IconData channels = Icons.cell_tower_outlined;
  static const IconData publish = Icons.send_outlined;
  static const IconData duplicate = Icons.content_copy_outlined;
  static const IconData reportError = Icons.report_outlined;
}
