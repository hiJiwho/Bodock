import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:typed_data';

/// Pure-Dart CP949 / EUC-KR decoder covering all 11,172 Korean Hangul syllables,
/// Jamo, and KS X 1001 punctuation/symbols (lead bytes 0x81..0xC8).
/// Used by Comcigan direct timetable parsing to eliminate mojibake on Windows/Android.
class BodockCp949Decoder {
  BodockCp949Decoder._();

  static const int _minLead = 0x81;
  static const int _maxLead = 0xC8;
  static const int _minTrail = 0x41;
  static const int _maxTrail = 0xFE;
  static const int _cols = _maxTrail - _minTrail + 1;

  static Uint16List? _table;

  static Uint16List _ensureTable() {
    final existing = _table;
    if (existing != null) return existing;
    final compressed = base64Decode(_compressedTableBase64);
    final raw = Uint8List.fromList(gzip.decode(compressed));
    final bd = ByteData.sublistView(raw);
    final count = raw.length ~/ 2;
    final table = Uint16List(count);
    for (var i = 0; i < count; i++) {
      table[i] = bd.getUint16(i * 2, Endian.little);
    }
    _table = table;
    return table;
  }

  /// Decodes raw CP949 / EUC-KR [bytes] into a Dart UTF-16 [String].
  /// Automatically falls back to UTF-8 if [bytes] is already valid UTF-8 with multibyte sequences.
  static String decode(List<int> bytes, {bool preferUtf8 = true}) {
    if (bytes.isEmpty) return '';
    if (preferUtf8) {
      try {
        final utf8Text = utf8.decode(bytes, allowMalformed: false);
        return utf8Text;
      } catch (_) {
        // Not valid strict UTF-8 — decode as CP949 below.
      }
    }
    return decodeCp949Only(bytes);
  }

  /// Strictly decodes [bytes] using the CP949 table (without UTF-8 shortcut).
  static String decodeCp949Only(List<int> bytes) {
    if (bytes.isEmpty) return '';
    final table = _ensureTable();
    final out = StringBuffer();
    var i = 0;
    while (i < bytes.length) {
      final b1 = bytes[i] & 0xFF;
      if (b1 < 0x80) {
        if (b1 != 0) out.writeCharCode(b1);
        i++;
        continue;
      }
      if (i + 1 < bytes.length) {
        final b2 = bytes[i + 1] & 0xFF;
        if (b1 >= _minLead &&
            b1 <= _maxLead &&
            b2 >= _minTrail &&
            b2 <= _maxTrail) {
          final codeUnit = table[(b1 - _minLead) * _cols + (b2 - _minTrail)];
          if (codeUnit != 0) {
            out.writeCharCode(codeUnit);
            i += 2;
            continue;
          }
        }
        // If b1 is outside valid lead range (e.g. 0x80, 0xC9..0xFF) or b2 is
        // ASCII (< 0x80), advance only by 1 so stray noise bytes never swallow
        // a following valid Hangul lead byte or JSON delimiter ('"', ',', '}').
        i += (b1 < _minLead || b1 > _maxLead || b2 < _minTrail || b2 > _maxTrail) ? 1 : 2;
        continue;
      }
      i++;
    }
    return out.toString();
  }

  /// Attempts to repair a Latin-1-misdecoded CP949 string (e.g. from ISO-8859-1 HTTP response).
  static String repairMojibake(String input) {
    if (input.isEmpty) return '';
    // If string contains Latin-1 high bytes (0x81..0xFF) and no Hangul, try CP949 re-decode.
    final hasHangul = RegExp(r'[\uAC00-\uD7A3]').hasMatch(input);
    final hasHighLatin = input.codeUnits.any((c) => c >= 0x81 && c <= 0xFF);
    if (!hasHangul && hasHighLatin && input.codeUnits.every((c) => c <= 0xFF)) {
      final decoded = decodeCp949Only(input.codeUnits);
      if (RegExp(r'[\uAC00-\uD7A3]').hasMatch(decoded)) {
        return decoded
            .replaceAll('\uFFFD', '')
            .replaceAll('\x00', '')
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
      }
    }
    return input
        .replaceAll('\uFFFD', '')
        .replaceAll('\x00', '')
        .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static const String _compressedTableBase64 =
    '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'
    'b7Ybqg5Th6sj1JHqKHW0OkYdq45TJ6gT1UnqZHWKOlWdpk5XZ6gz1VnqbHWOOledp84v4BeoC9Wv'
    '1EXqYnWJulRdpi5XV6hfqyvVVepq9Rt1jbpWXad+q65XN6gb1c3qFnWruk3dru5Qd6q71B/V3eoe'
    'da96QD2kHlGPqsfU4+oJ9aQKq5iKq4zKqpzKq4Iqq7pqqKZqqbbqqb4aqpGar55ST6tn1J/Vs+o5'
    '9bx6Ub2iXlV/U6+p19Ub6i31tnpHvaveU++rD9SH6l/qI/Wx+kR9pv6jvlBfqv+pr9TXalotpBXW'
    'MrUiWlGtmFZcK6GV1N7WSmmltTJaWa2cVl57V6uoVdLe0yprVbSqWraWo8W1OlpdrZ5WX2uo5WlJ'
    'rbHWRGumtdRaaW20tlo7rYPWUeukfah11rpoXbXuWi+tt/aJ1kfrq/XTBmgDtQJ7PLTB2hBtqDZM'
    'G659oY3QRmqjtLHaBG2iNkmbrE3RpmrTtRnaTG22Nkebq83XFmgLC/ivtEXaYm2JtlRbpi3XVmhf'
    'a6u01do32hptrbZO26ht0jZrW7St2nbtB22HtlPbpe3R9mkHtIPaIe2IdlQ7oZ3UIA3WEA3TcI3Q'
    'SI3SaI3RWI3TeE3QRE3WFE3VNE3XDC2lWZqtuZqn+VqoRVq+9pN2SjutndHOaue0C9pF7ZL2q3ZZ'
    'u6Jd1a5p17Ub2k3tlnZbu6Pd1e5pf2r3tQfaQ+2x9rf2VHumPdf+0f7VXmgvtddaWiukF9Yz9SJ6'
    'Ub2Y/pZeXC+hl9RL6+/o5fTy+rt6Bb2iXkmvolfVq+nV9Ww9R6+lx/S4nqvX1uvpH+gNdUBP6k30'
    'pnozvbneQm+pt9Jb6230tno7vb3eQe+od9I/1Dvrb7bronfVu+nd9R76x3pPvZfeW++r99P76wP0'
    'gfogfbA+RP9cH6oP04frI/SR+ih9tD62gB+nf6mP1yfoE/Up+lR9uj5Dn6nP1ufoc/V5+nx9gb5Q'
    'X6wv1ZfrK/Sv9ZX6Kn21vlZfp3+rr9c36Bv1TfpmfYv+vb5V36Zv13foO/Uf9T36Xn2fvl8/oB/U'
    'j+hH9eP6Cf2kDuuIjuqYjuuETuuszuuCLuqSLuuKruqaruuGbuop3dJt3dFd3dN9PdBDPdLz9Z/0'
    'U/pp/Yz+s35WP6ef13/RL+gX9Uv6Ff2qfk2/rt/Ub+m39T/0O/pd/YH+l/5Yf6L/rT/Vn+sv9Ff6'
    'az2tFzIKG5lGllHEKGoUM0oYJY3SRhnjHaOsUc6oaFQyKhtVjKpGNaO6UcOoaWQbOUYtI9eobdQz'
    '6hsfGA2MhkYjAzASRp7xZruk0dhoYjQ1mhnNjRZGS6OV0dpoY7Q12hntjQ5GR6OT8aHRxehqfGR0'
    'M7obPYyPjZ4FfC+jt/GJ0cfoa/QzPjX6GwOMgcZnxiBjsDHE+NwYagwzhhtfGCOMkcYoY7Qxxhhr'
    'jDMmGBONycYUY6ox3ZhpzDJmG3OMucYCY6Gx2FhiLDWWGcuNFcZKY5Wx2lhjrDXWGeuNDcZG4ztj'
    'k7HZ2GJ8b2w1thnbjR+MHcZOY5fxo7Hb2GPsNfYZ+40DxkHjkHHYOGIcNY4Zx40TxkkDNCADNhAD'
    'NTADNwiDNCiDNhiDNTiDNwRDNCRDNhRDM3TDMEwjZViGbTiGa3iGbwRGaERGvvGTcco4bZwxfjbO'
    'GueM88ZF45Jx2bhiXDNuGL8bN41bxm3jrnHP+NN4YDw0/jIeGY+NJ8Yz47nxr/HCeGn8Z7wyXhdo'
    'lzYyzEJmYTPTzDKLmEXNYmZxs4RZ0nzbLGWWNsuYZc1yZnnzXbOCWdGsZL5nVjarmG/6qub7ZjWz'
    'ulnDrGlmmzlmLTNu5pq1zTpmXbOeWd9sYDY0G5kJM89Mmk3MpmYzs7nZwmxptjLbmu3M9mYHs6PZ'
    'yfzQ7Gx2Mbua3czuZg/zY7On2cvsbX5i9jH7mv3MT83+5gBzoPmZOcgcbA4xPzeHmsPM4eYX5ghz'
    'pDnKHGuOM8ebE8yJ5mRzijnVnGZON2eYM8055lxznrnAXGh+ZS4yF5tLzGXmcnOF+bW50lxlrja/'
    'MdeYa8115rfmenODudH8ztxkbja3mFvNbeZ28wdzh7nT3GXuNveYe8195n7zgHnQPGQeNo+YR81j'
    '5nHzhHnSBE3IhE3ERE3MxE3CJE3KpE3G5EzeFEzJlE3FVE3N1E3DNM1UgXaWaZuO6Zqe6ZuBGZqR'
    'mW/+ZJ4yT5tnzJ/Ns+Y587z5i3nBvGheMn81L5tXzKsF/G/mNfO6ecP83bxp3jJvm3+Yd8175p/m'
    'ffOB+dB8bD4xn5rPzOfmv+ZL8z/zlfnaLJzKTGWliqSKpoql3koVT5VIlUyVSpVOlUmVTZVLlU9V'
    'SFVMVUq9l6qcqpKqmqqWqp6qkaqZyk7lpGqlYql4KjdVO1UvVT/VINUw1SiVSOWlkqnGqSappqlm'
    'qZap1qm2qXap9qkOqY6pTqkuqa6pHqneqU9SfVJ9UwNSg1NDUp+nhqdGpkalxqTGpsalxqcmpCam'
    'JqUmp6akpqZmpOak5qbmpeanFqQWphanlqSWpZanVqRWplalvkmtSa1NrUttSH2X2pzakvo+tS21'
    'I7UztSu1O7UntTe1P3UgdTB1KHU4dSR1NHUsdSJ1MgWmoBScQlJoCkvhKSJFp95sx6T4lJJSU1pK'
    'TxkpPxWm8lOnU2dSZ1PnUudTF1IXU5dSv6Yup66krqaup35P3UrdLuD/SN1J3U3dSz1MPUo9Tj1J'
    'PU39k/o39SL1MlXYyrSyrOJWCaukVcoqbZWxylrlrPLWu1YFq6JVyapiVbOqWzWsmla2lWPVsnKt'
    '2lZdq55V32pkJaw8q6nV3GpptbbaWG2tdlZHq5PV2epidbW6Wd2tHtbHVk+rl9Xb6msNsAZan1mD'
    'rMHWEGuYNdwaYY20RlmjrTHWWGuc9aU13ppgTbQmW1OsadYMa6Y1y5ptzbHmWgushdYia7G1xFpm'
    'LbdWWF9bK61V1mprrfWttcHaaH1nbbI2W1usbdZ2a4e109pl7bb2WHutfdZ+64B10DpiHbNOWCct'
    '0IIs2EIs3CIsyqItxhIs0ZIs2VIs3TIty7Itx3Itz/KtyHqzXb51yjptnbHOWues89Yv1gXronXJ'
    'umJdta5bN6zfrZvWLeu2dde6Z923HlgPrUfW4wL+ifW39dR6Zj23Xlgvrf+s11bayrAL2YXtTLuo'
    'XcwubpewS9ql7NJ2Gfsdu6xdzi5vV7Tfs6vYVe337Wp2dbuGnWPXsuN2rl3brmvXs+vbH9gN7IZ2'
    'IzvPbmw3tZvbLeyWdiu7rd3O7mB3tDvZne0udlf7I7ub3cPuZX9iD7IH20PsofYwe7g9wh5pj7JH'
    '22PssfY4e7w9wZ5kT7an2FPtafZ0e4Y9055jz7Xn2wvshfYSe6m9zF5ur7LX2d/a6+2N9mZ7i73V'
    '3mHvsn+0d9t77L32Afuofcw+bp+wT9qwjdiYjduETdm0zdiszdm8LdiyrduGbdop27Jt27N9O7Tz'
    '7VP2afuM/bN91j5nn7cv2BftS/avdoF1J/uq/Zt9zb5u37Bv2rfs2/Yd+659z75vP7Af2n/Zj+zH'
    '9hP7b/up/cx+bv9j/2u/KOBf2v/Zr+zXdtou7GQ6RZyiTjGnuFPSedsp5ZR2yjjlnHedSs57TmWn'
    'ilPVqe7UcLKdHKeWE3dyndpOHaeuU8+p7zR0ACfPSTqNnSZOU6eZ08Jp6bRy2jhtnXZOB6ej08n5'
    '0OnsdHG6Ot2dHk4vp7fzidPH6ev0c/o7A5yBzmfOIGewM8T53BnqDHOGO184I5yRzihntDPGGeuM'
    'c750xjsTnInOJGeyM8WZ6sxwZjqznTnOXGe+s9D5ylnkLHaWOMudr51vnDXOWmeDs9H5ztnkbHa2'
    'OFudbc525wdnh7PT2eX86Oxx9jkHnIPOIeewc8Q56hx3TjgnHdCBHNhBHNTBHNwhHNKhHNphHNbh'
    'HN4RHNlRHNXRnAJrho7hpBzLsR3X8RzfCZ3IyXd+ck45p50zzjnnF+eic8n51bnsXHGuOtedG87N'
    'Av6Wc9v5w7nj3HXuOX86950HzkPnL+eR89h54vztPHOeO/84/zovnJfOayftFHILu5luMfctt7hb'
    'wi3plnYzgEJAYYDJiNfMrXksIxOAMirUjOe0TrfOea9m5Zrv16xW812gAvAWUBwoAZQE3gZKAaWB'
    'MsA7QFkAyzif8Tzji5zROWNyquc0zkEz8moma2Zm18/+LX0tfTPdMbd9bs2cwznlahXOKZYzIqdv'
    'ztGMVjWL5hbJ9eP58Shux634/vi+OBHH41JcjG/O/i57U/aW7O+zywMTcibmVMlpk1Mtp0lO/ZwP'
    'ct7KKZmzKmd1zvKcFTn1curm1M6pk3M9/Y5bzi3vvutWcCu6ldzKbhW3qvu+W82t7tZwa7rZbo5b'
    'y425cTfXre3Wceu69dz67pvtGrgN3UYu4CbcPDfpNnGbus3c5m4Lt6Xbym3ttnHbuu3c9m4Ht6Pb'
    'yf3Q7ex2cbsW8B+53dzubg/3Y7en28vt7fZ1+7n93QHuQHeQO9gd4n7uDnWHucPdke5od4w71h3n'
    'fumOdye4E93J7hR3qns6++fsjJzMHDJj2P88Or8Uvlz4YuELhdmMS4X3ZygZPxVumFM2p0zOoYzi'
    '2UBNLa7GmTgdH537Re6I3DG543JH5e7IceIH4z/FT8U3xw/FD8ePxY/Gj8SPx7/MLZNbOvf93Oq5'
    'dEbNmtk1t2Zvz96RvS37h+zJueNzJ+ROyl2S935exWw7mZOtJ39JZmeDNQtsbv//MKa7M9yZ7mx3'
    'jjvXnefOdxe4C91F7mJ3ibvUXeYud1e4X7sr3VXuanetu85d725wNxZot8nd7G5xv3e3utvc7e5O'
    '90d3j7vX3efudw+4B91D7mH3iHvUPeYed0+4J13QhVy4gEdc1MVc3CVc0qVc2mVc1uVc3hVc0ZVc'
    '2VVc3TXclGu5ruu7gRu6kZvvnnZ/ds+7v7iX3ELpwunMdFa6SLpoulj6rXTxdIl0yfTb6VLp0uky'
    '6XfSZdPl0uXT76YrpCumK6XfS1dOV0lXTb+frpaunq6RrpnOTueka6Vj6Xg6N107XSddN10vXT/9'
    'QbpBumG6URpIJ9J56WS6cbpJumm6Wbp5ukW6ZbpV+la6Tbptul26fbpDumO6U/rDdOd0l3TX9Efp'
    'bunu6R7pj9M9073SvdOfpPuk+6b7pT9N908PSA9Mf5YelB6cHpL+PD00fSN9xb3qXnNvuDfdW+4f'
    '7h33rnvPfeA+dp+4f7tP3Wfuc/eF+9J95b52024hr7CX6WV5BfZwe0W9Yl4Jr7RXxnvHK+uV88p7'
    'FbyKXiWvslfFq+q971Xzqns1vJpetpfj1fJiXryAz/Vqe3W8el597wOvgdfQa+QBXsLL85JeY6+J'
    '19Rr5jX3WngtvVZea6+N19Zr57X3OngdvU7eh15nr4uXSOQlkonGiSaJpolmieaJFomWiVaJ1ok2'
    'ibaJdon2iQ6JjolOiQ8TnRNdEl0THyW6JboneiQ+TvRM9Er0TnyS6JPom+iX+DTRPzEgMTDxWWJQ'
    'YnBiSOLzxNDEsMTwxBeJEYmRiVGJ0YkxibGJcYkvE+MTExITE5MSkxNTElMT0xLTEzMSMxOzErMT'
    'cxJzE/MS8xMLEgsTXyUWJRYnliSWJpYllidWJL5OrEysSqxOfJNYk1ibWJf4NrE+sSHR1fvI6+Z1'
    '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'
    'QingagAA';
}

/// Parsed elective simultaneous-group subject (e.g., `A_물리`, `B_화학`, `동시그룹`).
class BodockElectiveSubject {
  const BodockElectiveSubject({
    required this.raw,
    required this.subjectName,
    this.groupPrefix,
    this.isSimultaneousGroup = false,
  });

  final String raw;
  final String subjectName;
  final String? groupPrefix;
  final bool isSimultaneousGroup;

  String get displayLabel =>
      isSimultaneousGroup && groupPrefix != null && groupPrefix!.isNotEmpty
          ? '[$groupPrefix] $subjectName'
          : subjectName;
}

/// Parses Comcigan high-school elective simultaneous group prefixes (`A_물리`, `B-화학`, `동시A_생명`).
class BodockComciganElectiveParser {
  BodockComciganElectiveParser._();

  static final RegExp _prefixRe = RegExp(
    r'^(?:동시(?:그룹)?\s*)?([A-Za-z0-9가-힣]{1,3})\s*[_\-/·]\s*(.+)$',
  );

  static BodockElectiveSubject parse(String rawSubject) {
    final cleaned = BodockCp949Decoder.repairMojibake(rawSubject);
    if (cleaned.isEmpty) {
      return const BodockElectiveSubject(raw: '', subjectName: '');
    }
    final match = _prefixRe.firstMatch(cleaned);
    if (match != null) {
      final prefix = match.group(1)!.trim().toUpperCase();
      final subj = match.group(2)!.trim();
      if (subj.isNotEmpty) {
        return BodockElectiveSubject(
          raw: cleaned,
          subjectName: subj,
          groupPrefix: prefix,
          isSimultaneousGroup: true,
        );
      }
    }
    return BodockElectiveSubject(
      raw: cleaned,
      subjectName: cleaned,
    );
  }
}
