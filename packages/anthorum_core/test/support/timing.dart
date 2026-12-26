import 'dart:io';

/// How long a piece of work may take in a test. [strict] is the real limit; it
/// holds only where ANTHORUM_TIMING is set (the nightly run, one test at a
/// time). Anywhere else the machine may be busy with other tests, so ten times
/// that: it still catches work that grows with the square of its input.
Duration timeLimit(Duration strict) =>
    Platform.environment['ANTHORUM_TIMING'] == null ? strict * 10 : strict;
