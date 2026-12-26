/// Statutory Korean school meal allergen catalog (codes 1..19).
class BodockAllergenCatalog {
  const BodockAllergenCatalog._();

  static const Map<int, String> names = <int, String>{
    1: '난류',
    2: '우유',
    3: '메밀',
    4: '땅콩',
    5: '대두',
    6: '밀',
    7: '고등어',
    8: '게',
    9: '새우',
    10: '돼지고기',
    11: '복숭아',
    12: '토마토',
    13: '아황산류',
    14: '호두',
    15: '닭고기',
    16: '쇠고기',
    17: '오징어',
    18: '조개류',
    19: '잣',
  };

  /// Returns the statutory Korean name for [code], or `null` if unknown.
  static String? nameOf(int code) => names[code];

  /// Maps a sequence of allergen codes to their statutory Korean names.
  static List<String> namesForCodes(Iterable<int> codes) {
    final result = <String>[];
    for (final code in codes) {
      final label = names[code];
      if (label != null) {
        result.add(label);
      }
    }
    return result;
  }
}

/// Normalized representation of a single school meal dish and its allergens.
class BodockParsedDish {
  const BodockParsedDish({
    required this.raw,
    required this.name,
    required this.allergyCodes,
  });

  final String raw;
  final String name;
  final List<int> allergyCodes;

  bool get hasAllergens => allergyCodes.isNotEmpty;

  List<String> get allergyNames =>
      BodockAllergenCatalog.namesForCodes(allergyCodes);

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'raw': raw,
      'name': name,
      'allergyCodes': List<int>.from(allergyCodes),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! BodockParsedDish) return false;
    if (raw != other.raw ||
        name != other.name ||
        allergyCodes.length != other.allergyCodes.length) {
      return false;
    }
    for (var i = 0; i < allergyCodes.length; i++) {
      if (allergyCodes[i] != other.allergyCodes[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(raw, name, Object.hashAll(allergyCodes));

  @override
  String toString() =>
      'BodockParsedDish(name: $name, allergyCodes: $allergyCodes)';
}

/// Zero-dependency parser for NEIS raw dish strings and legacy Boardest
/// `MealDishItem` JSON objects.
class BodockMealDishParser {
  const BodockMealDishParser._();

  /// Matches parenthesized allergen code lists anywhere in a dish string,
  /// e.g. `(1.5.6.16)`, `(1.5.6.)`, `(5, 6, 10)`, or full-width `（1.5.6）`.
  static final RegExp _parenthesizedCodesPattern =
      RegExp(r'[\(（]\s*(\d+(?:[.,\s]+\d+)*)[.,\s]*[\)）]');

  /// Matches trailing bare dot-separated allergen codes without parentheses,
  /// e.g. `돈육김치찌개 5.6.9.10.`.
  static final RegExp _trailingBareCodesPattern =
      RegExp(r'(?:^|\s)(\d+(?:\.\d+)+)\.?$');

  static final RegExp _codeTokenSplitter = RegExp(r'[.,\s]+');
  static final RegExp _multiSpacePattern = RegExp(r'\s{2,}');
  static final RegExp _neisLineSplitter = RegExp(r'<br\s*/?>|\r?\n', caseSensitive: false);

  /// Reverse mapping from legacy/canonical Korean allergen labels to statutory
  /// codes (1..19).
  static const Map<String, List<int>> _labelToCodes = <String, List<int>>{
    '난류': <int>[1],
    '계란': <int>[1],
    '달걀': <int>[1],
    '알류': <int>[1],
    '우유': <int>[2],
    '유제품': <int>[2],
    '메밀': <int>[3],
    '땅콩': <int>[4],
    '대두': <int>[5],
    '콩': <int>[5],
    '밀': <int>[6],
    '밀가루': <int>[6],
    '고등어': <int>[7],
    '게': <int>[8],
    '새우': <int>[9],
    '갑각': <int>[8, 9],
    '갑각류': <int>[8, 9],
    '돼지': <int>[10],
    '돼지고기': <int>[10],
    '돈육': <int>[10],
    '복숭아': <int>[11],
    '토마토': <int>[12],
    '아황산': <int>[13],
    '아황산류': <int>[13],
    '아황산염': <int>[13],
    '호두': <int>[14],
    '닭': <int>[15],
    '닭고기': <int>[15],
    '계육': <int>[15],
    '소고기': <int>[16],
    '쇠고기': <int>[16],
    '소': <int>[16],
    '우육': <int>[16],
    '오징어': <int>[17],
    '조개': <int>[18],
    '조개류': <int>[18],
    '패류': <int>[18],
    '굴': <int>[18],
    '전복': <int>[18],
    '홍합': <int>[18],
    '잣': <int>[19],
  };

  /// Parses a single dish [entry], which may be:
  /// - a raw NEIS dish string (with mid-string or trailing `(1.5.6.16)` or
  ///   comma-separated codes),
  /// - a legacy Boardest `MealDishItem` JSON `Map` (with `name`/`raw`,
  ///   `allergyCodes`, and/or Korean string `allergies`), or
  /// - an existing [BodockParsedDish].
  static BodockParsedDish parse(dynamic entry) {
    if (entry is BodockParsedDish) {
      return entry;
    }

    if (entry is Map) {
      return _parseMap(entry);
    }

    final raw = entry == null ? '' : entry.toString().trim();
    return _parseRawString(raw);
  }

  /// Parses a list of mixed NEIS strings and/or legacy `MealDishItem` maps.
  static List<BodockParsedDish> parseList(Iterable<dynamic> entries) {
    final dishes = <BodockParsedDish>[];
    for (final entry in entries) {
      final parsed = parse(entry);
      if (parsed.name.isNotEmpty || parsed.raw.isNotEmpty) {
        dishes.add(parsed);
      }
    }
    return dishes;
  }

  /// Splits a NEIS `DDISH_NM` field (`<br/>` or newline separated) and parses
  /// every dish entry.
  static List<BodockParsedDish> parseNeisMenuString(String neisMenu) {
    if (neisMenu.trim().isEmpty) return const <BodockParsedDish>[];
    final parts = neisMenu.split(_neisLineSplitter);
    return parseList(parts);
  }

  static BodockParsedDish _parseMap(Map<dynamic, dynamic> map) {
    String? nonBlank(Object? value) {
      if (value == null) return null;
      final text = value.toString().trim();
      return text.isEmpty ? null : text;
    }

    final rawField = nonBlank(map['raw']);
    // Treat blank name/dish/title fields as missing so a map like
    // `{'name': '  ', 'raw': '현미밥(1)'}` still resolves its dish name.
    final nameField = nonBlank(map['name']) ??
        nonBlank(map['dish']) ??
        nonBlank(map['title']) ??
        rawField ??
        '';
    final raw = rawField ?? nameField;

    // Extract any embedded NEIS codes from the name string itself.
    final fromName = _parseRawString(nameField);
    final codeSet = <int>{...fromName.allergyCodes};

    // Merge explicit numeric allergyCodes if present.
    _collectCodes(map['allergyCodes'], codeSet);

    // Merge legacy Korean allergen labels or mixed entries from `allergies`.
    _collectCodes(map['allergies'], codeSet);

    final sortedCodes = codeSet.toList()..sort();
    return BodockParsedDish(
      raw: raw,
      name: fromName.name,
      allergyCodes: List<int>.unmodifiable(sortedCodes),
    );
  }

  static BodockParsedDish _parseRawString(String raw) {
    if (raw.isEmpty) {
      return const BodockParsedDish(
        raw: '',
        name: '',
        allergyCodes: <int>[],
      );
    }

    final codeSet = <int>{};
    var cleaned = raw;

    // 1. Extract and strip all parenthesized allergen code groups anywhere in
    // the string (only when every token inside is a valid 1..19 code).
    cleaned = cleaned.replaceAllMapped(_parenthesizedCodesPattern, (match) {
      final inner = match.group(1) ?? '';
      final parsed = _tryParseStrictCodeList(inner);
      if (parsed == null || parsed.isEmpty) {
        return match.group(0)!;
      }
      codeSet.addAll(parsed);
      return ' ';
    });

    // 2. Handle trailing bare dot-separated allergen codes (e.g. `김치찌개 5.6.9.`).
    final trailingMatch = _trailingBareCodesPattern.firstMatch(cleaned);
    if (trailingMatch != null) {
      final inner = trailingMatch.group(1) ?? '';
      final parsed = _tryParseStrictCodeList(inner);
      if (parsed != null && parsed.isNotEmpty) {
        codeSet.addAll(parsed);
        cleaned = cleaned.substring(0, trailingMatch.start);
      }
    }

    cleaned = cleaned.replaceAll(_multiSpacePattern, ' ').trim();
    final sortedCodes = codeSet.toList()..sort();

    return BodockParsedDish(
      raw: raw,
      name: cleaned,
      allergyCodes: List<int>.unmodifiable(sortedCodes),
    );
  }

  static List<int>? _tryParseStrictCodeList(String text) {
    final tokens = text
        .split(_codeTokenSplitter)
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toList(growable: false);
    if (tokens.isEmpty) return null;

    final codes = <int>[];
    for (final token in tokens) {
      final value = int.tryParse(token);
      if (value == null || !BodockAllergenCatalog.names.containsKey(value)) {
        return null;
      }
      codes.add(value);
    }
    return codes;
  }

  static void _collectCodes(dynamic source, Set<int> out) {
    if (source == null) return;
    if (source is Iterable) {
      for (final item in source) {
        _collectSingleItem(item, out);
      }
      return;
    }
    if (source is String) {
      final parts = source.split(RegExp(r'[,./·\s]+'));
      for (final part in parts) {
        _collectSingleItem(part, out);
      }
      return;
    }
    _collectSingleItem(source, out);
  }

  static void _collectSingleItem(dynamic item, Set<int> out) {
    if (item == null) return;
    if (item is int) {
      if (BodockAllergenCatalog.names.containsKey(item)) {
        out.add(item);
      }
      return;
    }
    if (item is num) {
      final code = item.toInt();
      if (BodockAllergenCatalog.names.containsKey(code)) {
        out.add(code);
      }
      return;
    }

    final text = item.toString().trim();
    if (text.isEmpty) return;

    final numeric = int.tryParse(text);
    if (numeric != null) {
      if (BodockAllergenCatalog.names.containsKey(numeric)) {
        out.add(numeric);
      }
      return;
    }

    final normalized = text.replaceAll(RegExp(r'\s+'), '');
    final exact = _labelToCodes[normalized];
    if (exact != null) {
      out.addAll(exact);
      return;
    }

    // Substring fallback for compound legacy strings (e.g. '돼지고기(국내산)',
    // '갑각류 알레르기').
    for (final entry in _labelToCodes.entries) {
      if (entry.key.length >= 2 && normalized.contains(entry.key)) {
        out.addAll(entry.value);
      }
    }
  }
}
