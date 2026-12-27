/// Text helpers shared with the app: Typst escaping both ways, ids made from
/// names, and English month and weekday names.
///
/// They are public because they kept being copied instead, some copies subtly
/// wrong. Anything writing a Typst string literal must use [typstString]:
/// getting it wrong produces a note that cannot compile, and the scanner's
/// fallback parser reads the result back as valid, so nothing complains.
///
/// `stringList` stays package-internal; it is a JSON-decoding helper with no
/// business outside `src/`.
library;

export 'src/values.dart'
    show
        escapeMarkup,
        foldAccents,
        foldSearch,
        monthNames,
        slugify,
        typstString,
        unescapeMarkup,
        urlEnd,
        unescapeTypstString,
        weekdayNames;
