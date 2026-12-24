import 'dart:convert';

/// Immutable value object representing a validated computer pairing credential.
class ParsedPairingCode {
  final String nodeUid;
  final String oneTimeCode;

  const ParsedPairingCode({
    required this.nodeUid,
    required this.oneTimeCode,
  });

  String get formatted => '$nodeUid-$oneTimeCode';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ParsedPairingCode &&
          other.nodeUid == nodeUid &&
          other.oneTimeCode == oneTimeCode);

  @override
  int get hashCode => Object.hash(nodeUid, oneTimeCode);

  @override
  String toString() => 'ParsedPairingCode($formatted)';
}

/// Pure domain parser for Agent-Pocket pairing codes and QR payloads.
///
/// Supported formats:
/// - Canonical QR URI: `AGENTPOCKET://PAIR/{UID}-{CODE}` / `ap://pair/{UID}-{CODE}`
/// - Query/fragment URIs:
///   - `agentpocket://pair?code={UID}-{CODE}` or `?u={UID}&c={CODE}`
///   - `https://pocket.astro/pair#u={UID}&c={CODE}` or `?u={UID}&c={CODE}` or `#{UID}-{CODE}`
/// - JSON payload: `{"uid":"...","code":"..."}` or `{"formatted":"{UID}-{CODE}"}`
/// - Direct manual code: `{UID}-{CODE}` (tolerates spaces and Unicode dashes `－—–`)
class PairingQrParser {
  PairingQrParser._();

  static final RegExp _uidPattern = RegExp(r'^[A-Z0-9_]{2,32}$');
  static final RegExp _codePattern = RegExp(r'^[A-Z0-9]{4,16}$');
  static final RegExp _unicodeDashPattern = RegExp(r'[－—–]');
  static final RegExp _embeddedTokenPattern = RegExp(
    r'([A-Z0-9_]{3,32})\s*[-－—–]\s*([A-Z0-9]{4,16})',
    caseSensitive: false,
  );

  static ParsedPairingCode? tryParse(
    String rawInput, {
    bool allowEmbeddedInText = false,
  }) {
    var s = rawInput.trim();
    if (s.isEmpty) return null;

    // Strip wrapping markdown backticks or quotes if copied from chat.
    while (s.length >= 2 &&
        ((s.startsWith('`') && s.endsWith('`')) ||
            (s.startsWith('"') && s.endsWith('"')) ||
            (s.startsWith("'") && s.endsWith("'")))) {
      s = s.substring(1, s.length - 1).trim();
    }
    if (s.isEmpty) return null;

    // 1. JSON payload
    if (s.startsWith('{') && s.endsWith('}')) {
      return _tryParseJson(s);
    }

    // 2. Schemeless pocket.astro/pair... shorthand
    final lower = s.toLowerCase();
    if (lower.startsWith('pocket.astro/')) {
      return _tryParseUri('https://$s');
    }

    // 3. Any URI containing a scheme (e.g. AGENTPOCKET://..., https://..., WIFI:..., mailto:...)
    if (!s.contains('\n') &&
        (s.contains('://') ||
            RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*:').hasMatch(s))) {
      return _tryParseUri(s);
    }

    // 4. Plain manual / direct pairing code: {UID}-{CODE}
    final direct = _tryParseDirectCode(s);
    if (direct != null) return direct;

    // 5. Optional clipboard convenience: extract {UID}-{CODE} from copied terminal lines
    // (disabled during camera barcode scanning so non-Agent-Pocket QR codes never false-match).
    if (allowEmbeddedInText && !s.contains('://')) {
      for (final m in _embeddedTokenPattern.allMatches(s)) {
        final cand = _buildIfValid(m.group(1) ?? '', m.group(2) ?? '');
        if (cand != null) return cand;
      }
    }
    return null;
  }

  static ParsedPairingCode? _tryParseJson(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final formatted =
          (decoded['formatted'] ?? decoded['pair_code'] ?? '').toString().trim();
      if (formatted.isNotEmpty) {
        return _tryParseDirectCode(formatted);
      }
      final uid =
          (decoded['uid'] ?? decoded['u'] ?? decoded['endpoint_short_id'] ?? '')
              .toString();
      final code =
          (decoded['code'] ?? decoded['c'] ?? decoded['one_time_code'] ?? '')
              .toString();
      return _buildIfValid(uid, code);
    } catch (_) {
      return null;
    }
  }

  static ParsedPairingCode? _tryParseUri(String raw) {
    Uri uri;
    try {
      uri = Uri.parse(raw);
    } catch (_) {
      return null;
    }
    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.toLowerCase();

    final isCustomScheme = scheme == 'agentpocket' || scheme == 'ap';
    final isOfficialWeb =
        (scheme == 'https' || scheme == 'http') && host == 'pocket.astro';
    if (!isCustomScheme && !isOfficialWeb) {
      return null;
    }

    // Merge query parameters and fragment parameters (e.g. #u=104829&c=K7M4Q2 or #104829-K7M4Q2).
    final params = <String, String>{};
    uri.queryParameters.forEach((k, v) {
      params[k.toLowerCase()] = v;
    });
    if (uri.fragment.isNotEmpty) {
      final cleanFrag = uri.fragment.replaceAll(RegExp(r'^/+|/+$'), '');
      if (cleanFrag.contains('=')) {
        try {
          Uri.splitQueryString(cleanFrag).forEach((k, v) {
            params[k.toLowerCase()] = v;
          });
        } catch (_) {}
      } else {
        final fromFrag = _tryParseDirectCode(cleanFrag);
        if (fromFrag != null) return fromFrag;
      }
    }

    final combined = params['code'] ?? params['pair_code'] ?? '';
    if (combined.contains('-') || _unicodeDashPattern.hasMatch(combined)) {
      final parsed = _tryParseDirectCode(combined);
      if (parsed != null) return parsed;
    }

    final uid = params['u'] ?? params['uid'] ?? params['node'] ?? '';
    final code = params['c'] ?? params['code'] ?? '';
    if (uid.isNotEmpty && code.isNotEmpty) {
      return _buildIfValid(uid, code);
    }

    // Check path segments: e.g. AGENTPOCKET://PAIR/WU2XSR4A-R4BG5N or https://pocket.astro/pair/WU2XSR4A-R4BG5N
    final segments = uri.pathSegments.where((seg) => seg.isNotEmpty).toList();
    if (segments.isNotEmpty) {
      final tail = segments.last;
      final parsed = _tryParseDirectCode(tail);
      if (parsed != null) return parsed;
    }
    // Also support agentpocket://WU2XSR4A-R4BG5N where host carries the code
    if (isCustomScheme && host.isNotEmpty && host != 'pair') {
      final parsed = _tryParseDirectCode(uri.host);
      if (parsed != null) return parsed;
    }
    return null;
  }

  static ParsedPairingCode? _tryParseDirectCode(String raw) {
    final normalized = raw
        .trim()
        .replaceAll(RegExp(r'\s+'), '')
        .replaceAll(_unicodeDashPattern, '-')
        .toUpperCase();
    final firstDash = normalized.indexOf('-');
    if (firstDash <= 0 || firstDash >= normalized.length - 1) return null;
    // Reject strings with multiple hyphens so URLs or random tokens don't false-match.
    if (normalized.indexOf('-', firstDash + 1) != -1) return null;
    final uid = normalized.substring(0, firstDash);
    final code = normalized.substring(firstDash + 1);
    return _buildIfValid(uid, code);
  }

  static ParsedPairingCode? _buildIfValid(String rawUid, String rawCode) {
    final uid = rawUid.trim().toUpperCase();
    final code = rawCode.trim().toUpperCase();
    if (!_uidPattern.hasMatch(uid) || !_codePattern.hasMatch(code)) {
      return null;
    }
    return ParsedPairingCode(nodeUid: uid, oneTimeCode: code);
  }
}
