import 'package:unorm_dart/unorm_dart.dart' as unorm;

/// Lowercase without accents, so "eti" finds "Ética".
String foldAccents(String s) =>
    unorm.nfd(s).replaceAll(RegExp(r'[\u0300-\u036f]'), '').toLowerCase();
