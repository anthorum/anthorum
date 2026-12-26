// A made-up PDF, open and locked (its password is "stairs"). Both need the
// phone's own PDF engine, so test/app_shell/every_page_test.dart leaves them out.
import 'dart:convert';

import 'package:anthorum/pdf/pdf_reader_screen.dart';
import 'package:anthorum_core/scanner.dart' show Passage;

import 'every_page.dart';

final Map<String, OpenPage> pdfPages = {
  'PdfReaderScreen': (context) => openPage(
    context,
    PdfReaderScreen(
      bytes: base64Decode(_open),
      path: 'research/stairs.pdf',
      database: null,
      passageIdStem: 'stairs',
      passages: const [
        Passage(id: 'stairs-p1-a1b', page: 1, quote: 'Stairs of the harbour'),
      ],
      onSavePassage: (_) async => true,
      onCommentPassage: (_, _) async => true,
      onNewNoteFromPassage: (_) async {},
    ),
  ),
  '_PdfPasswordDialog': (context) => openPage(
    context,
    PdfReaderScreen(
      bytes: base64Decode(_locked),
      path: 'research/locked.pdf',
      database: null,
    ),
  ),
};

const _open =
    'JVBERi0xLjQKMSAwIG9iago8PCAvVHlwZSAvQ2F0YWxvZyAvUGFnZXMgMiAwIFIgPj4KZW5kb2'
    'JqCjIgMCBvYmoKPDwgL1R5cGUgL1BhZ2VzIC9LaWRzIFs0IDAgUiA2IDAgUl0gL0NvdW50IDIg'
    'Pj4KZW5kb2JqCjMgMCBvYmoKPDwgL1R5cGUgL0ZvbnQgL1N1YnR5cGUgL1R5cGUxIC9CYXNlRm'
    '9udCAvSGVsdmV0aWNhID4+CmVuZG9iago0IDAgb2JqCjw8IC9UeXBlIC9QYWdlIC9QYXJlbnQg'
    'MiAwIFIgL01lZGlhQm94IFswIDAgMzAwIDIwMF0gL0NvbnRlbnRzIDUgMCBSIC9SZXNvdXJjZX'
    'MgPDwgL0ZvbnQgPDwgL0YxIDMgMCBSID4+ID4+ID4+CmVuZG9iago1IDAgb2JqCjw8IC9MZW5n'
    'dGggNjEgPj4Kc3RyZWFtCkJUIC9GMSAxOCBUZiAzMCAxNTAgVGQgKFN0YWlycyBvZiB0aGUgaG'
    'FyYm91ciwgcGFnZSAxKSBUaiBFVAplbmRzdHJlYW0KZW5kb2JqCjYgMCBvYmoKPDwgL1R5cGUg'
    'L1BhZ2UgL1BhcmVudCAyIDAgUiAvTWVkaWFCb3ggWzAgMCAzMDAgMjAwXSAvQ29udGVudHMgNy'
    'AwIFIgL1Jlc291cmNlcyA8PCAvRm9udCA8PCAvRjEgMyAwIFIgPj4gPj4gPj4KZW5kb2JqCjcg'
    'MCBvYmoKPDwgL0xlbmd0aCA2MSA+PgpzdHJlYW0KQlQgL0YxIDE4IFRmIDMwIDE1MCBUZCAoU3'
    'RhaXJzIG9mIHRoZSBoYXJib3VyLCBwYWdlIDIpIFRqIEVUCmVuZHN0cmVhbQplbmRvYmoKeHJl'
    'ZgowIDgKMDAwMDAwMDAwMCA2NTUzNSBmIAowMDAwMDAwMDA5IDAwMDAwIG4gCjAwMDAwMDAwNT'
    'ggMDAwMDAgbiAKMDAwMDAwMDEyMSAwMDAwMCBuIAowMDAwMDAwMTkxIDAwMDAwIG4gCjAwMDAw'
    'MDAzMTcgMDAwMDAgbiAKMDAwMDAwMDQyNyAwMDAwMCBuIAowMDAwMDAwNTUzIDAwMDAwIG4gCn'
    'RyYWlsZXIKPDwgL1NpemUgOCAvUm9vdCAxIDAgUiA+PgpzdGFydHhyZWYKNjYzCiUlRU9GCg==';

const _locked =
    'JVBERi0xLjMKJeLjz9MKMSAwIG9iago8PAovVHlwZSAvQ2F0YWxvZwovUGFnZXMgMiAwIFIKPj'
    '4KZW5kb2JqCjIgMCBvYmoKPDwKL1R5cGUgL1BhZ2VzCi9LaWRzIFsgMyAwIFIgNiAwIFIgXQov'
    'Q291bnQgMgo+PgplbmRvYmoKMyAwIG9iago8PAovVHlwZSAvUGFnZQovUGFyZW50IDIgMCBSCi'
    '9NZWRpYUJveCBbIDAgMCAzMDAgMjAwIF0KL0NvbnRlbnRzIDQgMCBSCi9SZXNvdXJjZXMgPDwK'
    'L0ZvbnQgPDwKL0YxIDUgMCBSCj4+Cj4+Cj4+CmVuZG9iago0IDAgb2JqCjw8Ci9MZW5ndGggNj'
    'EKPj4Kc3RyZWFtCspkduX5RvfV1HjCs6+0XlUP93GsMqIa16Bo0BnmNPaPp2JBR+gyVvkEg/B6'
    'ZpqU//+jpiRDjuVHtBktY9UKZW5kc3RyZWFtCmVuZG9iago1IDAgb2JqCjw8Ci9UeXBlIC9Gb2'
    '50Ci9TdWJ0eXBlIC9UeXBlMQovQmFzZUZvbnQgL0hlbHZldGljYQo+PgplbmRvYmoKNiAwIG9i'
    'ago8PAovVHlwZSAvUGFnZQovUGFyZW50IDIgMCBSCi9NZWRpYUJveCBbIDAgMCAzMDAgMjAwIF'
    '0KL0NvbnRlbnRzIDcgMCBSCi9SZXNvdXJjZXMgPDwKL0ZvbnQgPDwKL0YxIDUgMCBSCj4+Cj4+'
    'Cj4+CmVuZG9iago3IDAgb2JqCjw8Ci9MZW5ndGggNjEKPj4Kc3RyZWFtCsxxUbD/5zPMab/SEx'
    'iB6BT0qgAtR/N5UcOkicKRvgwScqOF9OXixxbWuygQPPm4H4XVh2OGuV1ydW6DCuAKZW5kc3Ry'
    'ZWFtCmVuZG9iago4IDAgb2JqCjw8Ci9WIDIKL1IgMwovTGVuZ3RoIDEyOAovUCA0Mjk0OTY3Mj'
    'kyCi9GaWx0ZXIgL1N0YW5kYXJkCi9PIDxkM2EyMjA5ODE5NDA5MTM4YWQ2NzFhNDY1YmZkMDI1'
    'MzI2MDhhYzhkNTlmNzM2NTFjZTQ0MWVhNWQzNmQ0ODEzPgovVSA8OTg4OWUzYzQ4NjQ1ZDQ1Nm'
    'JlODkwZmRkZGVlNDdjZmQyOGJmNGU1ZTRlNzU4YTQxNjQwMDRlNTZmZmZhMDEwOD4KPj4KZW5k'
    'b2JqCnhyZWYKMCA5CjAwMDAwMDAwMDAgNjU1MzUgZiAKMDAwMDAwMDAxNSAwMDAwMCBuIAowMD'
    'AwMDAwMDY0IDAwMDAwIG4gCjAwMDAwMDAxMjkgMDAwMDAgbiAKMDAwMDAwMDI1NyAwMDAwMCBu'
    'IAowMDAwMDAwMzY4IDAwMDAwIG4gCjAwMDAwMDA0MzggMDAwMDAgbiAKMDAwMDAwMDU2NiAwMD'
    'AwMCBuIAowMDAwMDAwNjc3IDAwMDAwIG4gCnRyYWlsZXIKPDwKL1NpemUgOQovUm9vdCAxIDAg'
    'UgovSUQgWyA8MzEzOTY2MzA2NTM1MzU2NjMwMzU2NjYxMzgzNjM4MzUzNjM5NjE2MjMyMzU2Mj'
    'YyMzk2NDMwMzEzMzYzMzQzND4gPDMxMzk2NjMwNjUzNTM1NjYzMDM1NjY2MTM4MzYzODM1MzYz'
    'OTYxNjIzMjM1NjI2MjM5NjQzMDMxMzM2MzM0MzQ+IF0KL0VuY3J5cHQgOCAwIFIKPj4Kc3Rhcn'
    'R4cmVmCjg5MgolJUVPRgo=';
