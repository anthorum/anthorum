/// One statement of the graph with its proof (docs/graph-format.md).
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';

class ClaimSource {
  const ClaimSource({
    required this.id,
    this.line,
    this.page,
    this.cell,
    this.quote,
    this.sha,
  });
  final String id;
  final int? line, page;
  final String? cell, quote, sha;

  Map<String, Object> toJson() => {
    'id': id,
    'line': ?line,
    'page': ?page,
    'cell': ?cell,
    'quote': ?quote,
    'sha': ?sha,
  };
}

class Claim {
  const Claim({
    required this.s,
    required this.r,
    required this.o,
    required this.src,
    required this.by,
    required this.sure,
    this.why,
    this.maybe,
    required this.at,
    this.from,
    this.until,
    this.closed,
    this.replaces,
    this.text,
  });
  final String s, r, o, by, sure, at;
  final ClaimSource src;
  final String? why, from, until, closed, replaces, text;
  final List<String>? maybe;

  String toLine() => jsonEncode({
    's': s,
    'r': r,
    'o': o,
    'src': src.toJson(),
    'by': by,
    'sure': sure,
    if (maybe != null) 'maybe': maybe,
    if (why != null) 'why': why,
    'at': at,
    if (from != null) 'from': from,
    if (until != null) 'until': until,
    if (closed != null) 'closed': closed,
    if (replaces != null) 'replaces': replaces,
    if (text != null) 'text': text,
  });

  String get key => sha256
      .convert(utf8.encode(jsonEncode([s, r, o, src.id])))
      .toString()
      .substring(0, 16);

  static Claim fromJson(Map json) {
    String requiredString(Map map, String field, [String? label]) {
      final value = map[field];
      if (value is! String || value.isEmpty) {
        throw FormatException(label ?? field);
      }
      return value;
    }

    final s = requiredString(json, 's');
    final r = requiredString(json, 'r');
    final o = requiredString(json, 'o');
    final source = json['src'];
    if (source is! Map) throw const FormatException('src.id');
    final id = requiredString(source, 'id', 'src.id');
    final by = requiredString(json, 'by');
    final sure = requiredString(json, 'sure');
    final at = requiredString(json, 'at');
    return Claim(
      s: s,
      r: r,
      o: o,
      src: ClaimSource(
        id: id,
        line: source['line'] is int ? source['line'] : null,
        page: source['page'] is int ? source['page'] : null,
        cell: source['cell'] is String ? source['cell'] : null,
        quote: source['quote'] is String ? source['quote'] : null,
        sha: source['sha'] is String ? source['sha'] : null,
      ),
      by: by,
      sure: sure,
      at: at,
      why: json['why'] is String ? json['why'] : null,
      maybe:
          json['maybe'] is List &&
              (json['maybe'] as List).every((v) => v is String)
          ? (json['maybe'] as List).cast<String>()
          : null,
      from: json['from'] is String ? json['from'] : null,
      until: json['until'] is String ? json['until'] : null,
      closed: json['closed'] is String ? json['closed'] : null,
      replaces: json['replaces'] is String ? json['replaces'] : null,
      text: json['text'] is String ? json['text'] : null,
    );
  }
}
