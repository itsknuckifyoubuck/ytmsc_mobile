class ParsedTrack {
  final String title;
  final List<String> extractedGuests;

  const ParsedTrack({
    required this.title,
    required this.extractedGuests,
  });
}

class TrackParser {
  static final RegExp _featBracketRe = RegExp(
    r'\s*[\(\[]\s*(?:feat\.?|ft\.?|with|\+)\s*([^\)\]]+)[\)\]]',
    caseSensitive: false,
  );

  static final RegExp _featInlineRe = RegExp(
    r'\s+\b(?:feat\.?|ft\.?)\s+(.+)$',
    caseSensitive: false,
  );

  static final RegExp _prodRe = RegExp(
    r'\s*[\(\[]\s*prod\.?\s+[^\)\]]+[\)\]]',
    caseSensitive: false,
  );

  static final RegExp _noiseTagRe = RegExp(
    r'\s*[\(\[]\s*(?:official\s*(?:audio|video|music\s*video|visualizer)|lyrics?|audio|visualizer|hd|hq)\s*[\)\]]',
    caseSensitive: false,
  );

  static final RegExp _artistSplitRe = RegExp(
    r'\s*(?:/|,|;|\s+&\s+|\s+x\s+|\s+feat\.?\s+|\s+ft\.?\s+|\s+with\s+)\s*',
    caseSensitive: false,
  );

  static final RegExp scIndexPrefixRe = RegExp(r'^(\d{2,3})\s*-\s*(.+)$');

  /// Převede řetězec na bezpečný název souboru/složky:
  /// - v názvu skladby (isTitle=true) nahradí '/' mezerou
  /// - v názvu složky / hostů (isTitle=false) nahradí '/' za ', '
  static String sanitizeFsName(String name, {bool isTitle = false}) {
    var s = name.trim();
    s = isTitle ? s.replaceAll('/', ' ') : s.replaceAll('/', ', ');
    s = s.replaceAll(':', '-');
    s = s.replaceAll(RegExp(r'[*?"<>|\\]'), '');
    s = s.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
    s = s.replaceAll(RegExp(r'[.\s]+$'), '');
    return s.isEmpty ? 'Unknown' : s;
  }

  /// Rozdělí interprety a odstraní duplicity při zachování pořadí.
  static List<String> splitArtists(List<String> rawList) {
    final result = <String>[];
    final seen = <String>{};

    for (final item in rawList) {
      for (final part in item.split(_artistSplitRe)) {
        final clean = part.trim();
        if (clean.isNotEmpty && seen.add(clean.toLowerCase())) {
          result.add(clean);
        }
      }
    }
    return result;
  }

  /// Vyčistí název skladby a vytáhne hostující interprety.
  static ParsedTrack parseTrackTitle(String rawTitle, List<String> knownArtists) {
    var title = rawTitle.trim();

    if (title.contains(' - ')) {
      final idx = title.indexOf(' - ');
      final prefix = title.substring(0, idx);
      final rest = title.substring(idx + 3);

      final prefixArtists =
          splitArtists([prefix]).map((a) => a.toLowerCase()).toSet();
      final knownLower = knownArtists.map((a) => a.toLowerCase()).toSet();

      if (prefixArtists.isNotEmpty && knownLower.containsAll(prefixArtists)) {
        title = rest.trim();
      }
    }

    final extractedGuests = <String>[];

    title = title.replaceAllMapped(_featBracketRe, (match) {
      final guestsRaw = match.group(1) ?? '';
      extractedGuests.addAll(splitArtists([guestsRaw]));
      return '';
    });

    final inlineMatch = _featInlineRe.firstMatch(title);
    if (inlineMatch != null) {
      extractedGuests.addAll(splitArtists([inlineMatch.group(1) ?? '']));
      title = title.substring(0, inlineMatch.start);
    }

    title = title.replaceAll(_prodRe, '');
    title = title.replaceAll(_noiseTagRe, '');
    title = title.replaceAll(RegExp(r'\s{2,}'), ' ').trim();

    return ParsedTrack(
      title: title.isEmpty ? rawTitle.trim() : title,
      extractedGuests: extractedGuests,
    );
  }

  static int parseTrackNum(String val) {
    final firstPart = val.split('/').first.trim();
    return int.tryParse(firstPart) ?? 9999;
  }
}
