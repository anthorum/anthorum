// Feature: vaults
import 'package:flutter/foundation.dart';

/// Where reports go, `https://<key>@<host>/<project>`. Only our own builds have
/// it (a build secret), so a build from the source never asks and never sends.
const _address = String.fromEnvironment('ANTHORUM_REPORTS_DSN');

/// Error reports of a test version. Nothing is kept or sent before the person
/// agreed, and "off" deletes what still waits.
class ErrorReports extends ChangeNotifier {
  ErrorReports({this.address = _address});

  static ErrorReports instance = ErrorReports();

  final String address;

  /// This build can send reports at all.
  bool get available => address.isNotEmpty;

  /// The one question was not answered yet.
  bool get shouldAsk => available && _agreed == null;
  bool? _agreed;

  /// The person agreed.
  bool get on => available && _agreed == true;

  /// Tells whose report it is, such as `K7M-4QD`; empty until the first answer.
  String get code => '';

  /// When the last report reached us; null when none did.
  DateTime? get lastSent => null;

  Future<void> answer(bool agreed) async {
    _agreed = agreed;
    notifyListeners();
  }
}
