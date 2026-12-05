import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:http/http.dart' as http;

import '../runtime/bodock_module_manager.dart';
import '../theme/bodock_design_system.dart';

/// Boardest Cloud View ported into Bo-dock Layer 0 Kernel.
/// Supports both classroom (`mode == 'class'`) with real Firebase RTDB QR 1s
/// pairing + Stegano OTP and teacher (`mode == 'teacher'`) with real Google
/// Drive REST API v3, Canva Second-Layer launcher, and 6-digit Stegano OTP.
class BoardestCloudView extends StatefulWidget {
  const BoardestCloudView({
    super.key,
    required this.manager,
    this.mode = 'class',
  });

  final BodockModuleManager manager;
  final String mode;

  @override
  State<BoardestCloudView> createState() => _BoardestCloudViewState();
}

class _BoardestCloudViewState extends State<BoardestCloudView> {
  static const Color _bgDark = BodockColors.background;
  static const Color _surfaceDark = BodockColors.surface;
  static const Color _cardDark = BodockColors.card;
  static const Color _cyan = BodockColors.cyan;
  static const Color _purple = BodockColors.primary;
  static const Color _orange = BodockColors.warning;
  static const Color _green = BodockColors.success;

  static const String _passkeyRtdbBase =
      'https://jiwhosboardest-default-rtdb.firebaseio.com/passkey/sessions';
  static const String _driveFilesEndpoint =
      'https://www.googleapis.com/drive/v3/files';
  static const String _proofSalt = 'bst_passkey_v2_hmac_guard';

  /// Boardest exact Stegano OTP shuffle map keyed by `m = minute % 5`.
  static const List<List<String>> _steganoShuffleMap = [
    ['Y1', 'X1', 'X2', 'Y2', 'X3', 'X4'],
    ['X1', 'Y1', 'X2', 'X3', 'Y2', 'X4'],
    ['X1', 'X2', 'Y1', 'X3', 'X4', 'Y2'],
    ['Y1', 'X1', 'X2', 'X3', 'Y2', 'X4'],
    ['X1', 'Y1', 'X2', 'X3', 'X4', 'Y2'],
  ];

  // Shared Drive state
  String? _driveAccessToken;
  bool _usingLiveDrive = false;
  String? _driveStatusNote;
  String _selectedFolder = 'bst-save';
  bool _isLoadingFiles = false;
  List<Map<String, dynamic>> _files = [];

  // Class mode state (QR 1s Pairing + Stegano OTP)
  final TextEditingController _otpController = TextEditingController();
  bool _isAuthenticating = false;
  bool _isConnected = false;
  String? _otpError;
  String? _connectedCloudId;
  String? _connectedTotp;
  String? _connectedTeacherName;
  String? _qrSessionId;
  String? _qrChallenge;
  String? _qrPairUrl;
  String _qrStatusText = 'QR 1초 페어링 세션 준비 중...';
  bool _isCreatingQr = false;
  Timer? _qrPollTimer;
  DateTime? _qrStartedAt;

  // Teacher mode state
  String? _issuedOtp;
  int? _issuedBucket;
  bool _isIssuingOtp = false;

  static const List<({String id, String label, IconData icon, Color color})>
      _folders = [
    (
      id: 'bst-save',
      label: 'bst-save 수업 교안',
      icon: Icons.folder_special_rounded,
      color: _cyan,
    ),
    (
      id: 'bst-pen',
      label: 'bst-pen 학급 판서',
      icon: Icons.draw_rounded,
      color: _purple,
    ),
    (
      id: 'bst-textbookpro',
      label: 'bst-textbookpro 교과서',
      icon: Icons.menu_book_rounded,
      color: _orange,
    ),
  ];

  @override
  void initState() {
    super.initState();
    _bootstrapMode();
  }

  @override
  void didUpdateWidget(covariant BoardestCloudView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mode != widget.mode) {
      _stopQrPolling();
      _bootstrapMode();
    }
  }

  @override
  void dispose() {
    _stopQrPolling();
    _otpController.dispose();
    super.dispose();
  }

  Future<void> _bootstrapMode() async {
    if (widget.mode == 'teacher') {
      await _hydrateDriveToken();
      await _loadFolderFiles(_selectedFolder);
      await _issueTeacherOtp();
    } else {
      await _hydrateDriveToken();
      await _initQrSession();
      await _loadFolderFiles(_selectedFolder);
    }
  }

  void _stopQrPolling() {
    _qrPollTimer?.cancel();
    _qrPollTimer = null;
  }

  // ─────────────────────────────────────────────────────────────
  // Stegano OTP (exact m = minute % 5 shuffle map)
  // ─────────────────────────────────────────────────────────────

  ({String code, int minuteBucket}) _encodeSteganoOtp({
    required String cloudId,
    required String totp,
    DateTime? time,
  }) {
    final paddedCid = cloudId.padLeft(2, '0');
    final cid = paddedCid.substring(paddedCid.length - 2);
    final paddedTotp = totp.padLeft(4, '0');
    final t = paddedTotp.substring(paddedTotp.length - 4);
    final m = (((time ?? DateTime.now()).minute % 5) + 5) % 5;
    final tokens = <String, String>{
      'Y1': cid[0],
      'Y2': cid[1],
      'X1': t[0],
      'X2': t[1],
      'X3': t[2],
      'X4': t[3],
    };
    final code = _steganoShuffleMap[m].map((k) => tokens[k] ?? '0').join();
    return (code: code, minuteBucket: m);
  }

  ({String cloudId, String totp, int minuteBucket}) _decodeSteganoOtp(
    String code, {
    int minuteOffset = 0,
  }) {
    final targetTime = DateTime.now().add(Duration(minutes: minuteOffset));
    final m = ((targetTime.minute % 5) + 5) % 5;
    final order = _steganoShuffleMap[m];
    final extracted = <String, String>{};
    for (var i = 0; i < 6; i++) {
      extracted[order[i]] = code[i];
    }
    return (
      cloudId: '${extracted['Y1']}${extracted['Y2']}',
      totp:
          '${extracted['X1']}${extracted['X2']}${extracted['X3']}${extracted['X4']}',
      minuteBucket: m,
    );
  }

  // ─────────────────────────────────────────────────────────────
  // Drive Token Hydration & Real Google Drive REST API v3
  // ─────────────────────────────────────────────────────────────

  Future<String?> _hydrateDriveToken() async {
    try {
      final rawTeacherToken = await widget.manager.syscalls
          .kvGet('sys-auth', 'teacher_drive_token');
      final extractedTeacher = _extractTokenString(rawTeacherToken);
      if (extractedTeacher != null && extractedTeacher.isNotEmpty) {
        if (mounted) {
          setState(() => _driveAccessToken = extractedTeacher);
        } else {
          _driveAccessToken = extractedTeacher;
        }
        return extractedTeacher;
      }

      final session =
          await widget.manager.syscalls.kvGet('sys-auth', 'session_v1');
      final extractedSession = _extractTokenString(session);
      if (extractedSession != null && extractedSession.isNotEmpty) {
        if (mounted) {
          setState(() => _driveAccessToken = extractedSession);
        } else {
          _driveAccessToken = extractedSession;
        }
        return extractedSession;
      }

      final classToken =
          await widget.manager.syscalls.kvGet('sys-auth', 'class_drive_token');
      final extractedClass = _extractTokenString(classToken);
      if (extractedClass != null && extractedClass.isNotEmpty) {
        if (mounted) {
          setState(() => _driveAccessToken = extractedClass);
        } else {
          _driveAccessToken = extractedClass;
        }
        return extractedClass;
      }
    } catch (_) {}
    return _driveAccessToken;
  }

  String? _extractTokenString(dynamic raw) {
    if (raw == null) return null;
    if (raw is String) {
      final trimmed = raw.trim();
      return trimmed.isNotEmpty ? trimmed : null;
    }
    if (raw is Map) {
      for (final key in const ['accessToken', 'token', 'driveToken']) {
        final v = raw[key]?.toString().trim();
        if (v != null && v.isNotEmpty) return v;
      }
    }
    return null;
  }

  static const List<String> _textbookFolderAliases = [
    'bst-textbookpro',
    'bst-tbp',
    'bst-tbs',
    '교과서',
    'textbook',
  ];

  static const List<Map<String, dynamic>> _builtInKoreanTextbooks = [
    {
      'id': 'tbp_kr_math_1',
      'name': '중학 수학 1 · 2022 개정 스마트 교과서.tbp',
      'mimeType': 'application/vnd.bodock.tbp',
      'url': 'https://bdo.web.app/textbookpro/?book=math1',
      'isBuiltIn': true,
    },
    {
      'id': 'tbp_kr_science_1',
      'name': '통합과학 · 물질과 시스템 스마트 교과서.tbp',
      'mimeType': 'application/vnd.bodock.tbp',
      'url': 'https://bdo.web.app/textbookpro/?book=science1',
      'isBuiltIn': true,
    },
    {
      'id': 'tbp_kr_english_1',
      'name': '공통영어 1 · 듣기/독해 인터랙티브 교과서.tbp',
      'mimeType': 'application/vnd.bodock.tbp',
      'url': 'https://bdo.web.app/textbookpro/?book=english1',
      'isBuiltIn': true,
    },
    {
      'id': 'tbp_kr_info_1',
      'name': '정보 · 컴퓨팅 사고와 알고리즘 교과서.pdf',
      'mimeType': 'application/pdf',
      'url': 'https://bdo.web.app/pdf-pen/?doc=info1',
      'isBuiltIn': true,
    },
    {
      'id': 'tbp_kr_history_1',
      'name': '한국사 · 핵심 연표 및 사료 탐구.pdf',
      'mimeType': 'application/pdf',
      'url': 'https://bdo.web.app/pdf-pen/?doc=history1',
      'isBuiltIn': true,
    },
  ];

  Future<List<Map<String, dynamic>>?> _fetchRealGoogleDriveFiles(
    String folderName,
    String accessToken,
  ) async {
    final headers = <String, String>{
      'Authorization': 'Bearer $accessToken',
      'Accept': 'application/json',
    };

    final candidateNames = folderName == 'bst-textbookpro'
        ? _textbookFolderAliases
        : <String>[folderName];

    final folderIds = <String>[];
    for (final candidate in candidateNames) {
      final escaped = candidate.replaceAll("'", "\\'");
      final folderQuery =
          "name='$escaped' and mimeType='application/vnd.google-apps.folder' and trashed=false";
      final folderUri = Uri.parse(
        '$_driveFilesEndpoint?q=${Uri.encodeQueryComponent(folderQuery)}&fields=files(id,name)&pageSize=5',
      );
      final folderResp = await http
          .get(folderUri, headers: headers)
          .timeout(const Duration(seconds: 10));

      if (folderResp.statusCode == 401 || folderResp.statusCode == 403) {
        throw StateError(
          'Google Drive 인증 토큰이 만료되었거나 권한이 없습니다 (${folderResp.statusCode}).',
        );
      }

      if (folderResp.statusCode == 200) {
        final body = jsonDecode(folderResp.body);
        if (body is Map && body['files'] is List) {
          for (final item in body['files'] as List) {
            if (item is Map && item['id'] != null) {
              final fid = item['id'].toString();
              if (!folderIds.contains(fid)) folderIds.add(fid);
            }
          }
        }
      }
    }

    final seenIds = <String>{};
    final parsed = <Map<String, dynamic>>[];

    Future<void> queryAndCollect(String fileQuery) async {
      final filesUri = Uri.parse(
        '$_driveFilesEndpoint?q=${Uri.encodeQueryComponent(fileQuery)}&fields=files(id,name,mimeType,size,modifiedTime)&pageSize=50&orderBy=modifiedTime%20desc',
      );
      final filesResp = await http
          .get(filesUri, headers: headers)
          .timeout(const Duration(seconds: 12));
      if (filesResp.statusCode != 200) {
        throw StateError('Google Drive API 오류 (HTTP ${filesResp.statusCode})');
      }
      final decoded = jsonDecode(filesResp.body);
      final rawFiles = decoded is Map ? decoded['files'] : null;
      if (rawFiles is List) {
        for (final item in rawFiles) {
          if (item is Map) {
            final map = item.map((k, v) => MapEntry(k.toString(), v));
            final id = map['id']?.toString() ?? map['name']?.toString() ?? '';
            if (id.isNotEmpty && seenIds.add(id)) {
              parsed.add(map);
            }
          }
        }
      }
    }

    if (folderIds.isNotEmpty) {
      final parentExpr = folderIds.map((id) => "'$id' in parents").join(' or ');
      await queryAndCollect('($parentExpr) and trashed=false');
    }

    // If textbook folder is empty, also search Drive files matching .tbp/.pdf/.hwp/.pptx
    if (parsed.isEmpty && folderName == 'bst-textbookpro') {
      await queryAndCollect(
        "(name contains '.tbp' or name contains '.pdf' or name contains '.hwp' or name contains '.pptx') and trashed=false",
      );
    } else if (parsed.isEmpty && folderIds.isEmpty) {
      await queryAndCollect('trashed=false');
    }

    return parsed;
  }

  Future<void> _loadFolderFiles(String folder, {String? overrideToken}) async {
    setState(() {
      _selectedFolder = folder;
      _isLoadingFiles = true;
      _driveStatusNote = null;
    });

    final token = overrideToken ?? _driveAccessToken ?? await _hydrateDriveToken();

    if (token != null && token.isNotEmpty) {
      try {
        final driveFiles = await _fetchRealGoogleDriveFiles(folder, token);
        if (!mounted) return;
        final resolved = List<Map<String, dynamic>>.from(driveFiles ?? const []);
        var note = 'Google Drive v3 실시간 연동됨 (${resolved.length}개)';
        if (folder == 'bst-textbookpro' && resolved.isEmpty) {
          resolved.addAll(_builtInKoreanTextbooks);
          note = 'Drive 교과서 폴더가 비어 있어 기본 한국 교육과정 교과서 서가를 표시합니다.';
        }
        setState(() {
          _files = resolved;
          _usingLiveDrive = true;
          _driveStatusNote = note;
          _isLoadingFiles = false;
        });
        return;
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _usingLiveDrive = false;
          _driveStatusNote = 'Drive API fallback: $e';
        });
      }
    }

    // Fallback to kernel sys-drive service when no live OAuth token is present
    try {
      final res = await widget.manager.syscalls
          .ipcCall('sys-drive', 'listFiles', {'folder': folder});
      if (!mounted) return;
      final rawFiles = res is Map ? res['files'] : null;
      final parsed = <Map<String, dynamic>>[];
      if (rawFiles is List) {
        for (final item in rawFiles) {
          if (item is Map) {
            parsed.add(item.map((k, v) => MapEntry(k.toString(), v)));
          }
        }
      }
      if (folder == 'bst-textbookpro') {
        final existingIds = parsed.map((e) => e['id']?.toString()).toSet();
        for (final book in _builtInKoreanTextbooks) {
          if (!existingIds.contains(book['id'])) {
            parsed.add(book);
          }
        }
      }
      setState(() {
        _files = parsed;
        _usingLiveDrive = false;
        _driveStatusNote ??= folder == 'bst-textbookpro'
            ? 'CloudDock 스마트 교과서 서가 (${parsed.length}권)'
            : '로컬 캐시 목록 (교사 Drive 토큰 미연결)';
        _isLoadingFiles = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _files = [];
        _usingLiveDrive = false;
        _isLoadingFiles = false;
      });
    }
  }

  // ─────────────────────────────────────────────────────────────
  // Class Mode: Real Firebase RTDB QR 1-Second Pairing
  // ─────────────────────────────────────────────────────────────

  String _randomHex(int byteLength) {
    final rand = Random.secure();
    final bytes = List<int>.generate(byteLength, (_) => rand.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  Future<void> _initQrSession() async {
    _stopQrPolling();
    if (mounted) {
      setState(() {
        _isCreatingQr = true;
        _qrStatusText = 'Firebase RTDB 패스키 세션 생성 중...';
      });
    }

    final sessionId = 'bst_${_randomHex(12)}';
    final challenge = _randomHex(16);
    final challengeCommitment =
        sha256.convert(utf8.encode('$sessionId:$challenge')).toString();

    final now = DateTime.now().millisecondsSinceEpoch;
    final schoolName = widget.manager.schoolName.isNotEmpty
        ? widget.manager.schoolName
        : 'Boardest Smart School';
    final schoolId = widget.manager.schoolId;
    final deviceLabel = '${widget.manager.grade}-${widget.manager.classNo}';

    final payload = <String, dynamic>{
      'challengeCommitment': challengeCommitment,
      'createdAt': now,
      'expiresAt': now + 120000,
      'school': schoolName,
      'schoolId': schoolId,
      'room': deviceLabel,
      'status': 'waiting',
    };

    var pairUrl =
        'https://clouddock.web.app/connect?key=$sessionId&c=$challenge'
        '&school=${Uri.encodeComponent(schoolName)}'
        '&device=${Uri.encodeComponent(deviceLabel)}'
        '&schoolId=${Uri.encodeComponent(schoolId)}';

    var rtdbReady = false;
    try {
      final resp = await http
          .put(
            Uri.parse('$_passkeyRtdbBase/$sessionId.json'),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 6));
      rtdbReady = resp.statusCode >= 200 && resp.statusCode < 300;
    } catch (_) {
      rtdbReady = false;
    }

    if (!mounted) return;
    setState(() {
      _qrSessionId = sessionId;
      _qrChallenge = challenge;
      _qrPairUrl = pairUrl;
      _qrStartedAt = DateTime.now();
      _isCreatingQr = false;
      _qrStatusText = rtdbReady
          ? 'QR 스캔 대기 중 (1.5초 간격 실시간 승인 확인)'
          : '오프라인 세션 생성됨 (네트워크 연결 후 새로고침)';
    });

    if (rtdbReady) {
      _startQrPolling(sessionId, challenge);
    }
  }

  void _startQrPolling(String sessionId, String challenge) {
    _stopQrPolling();
    _qrPollTimer = Timer.periodic(const Duration(milliseconds: 1500), (_) async {
      if (!mounted) {
        _stopQrPolling();
        return;
      }
      final startedAt = _qrStartedAt;
      if (startedAt != null &&
          DateTime.now().difference(startedAt).inSeconds >= 120) {
        _stopQrPolling();
        if (mounted) {
          setState(() {
            _qrStatusText = 'QR 세션이 만료되었습니다. 새로고침 버튼을 눌러 재발급하세요.';
          });
        }
        return;
      }

      try {
        final resp = await http
            .get(Uri.parse('$_passkeyRtdbBase/$sessionId.json'))
            .timeout(const Duration(seconds: 4));
        if (resp.statusCode != 200 || resp.body.isEmpty || resp.body == 'null') {
          return;
        }
        final decoded = jsonDecode(resp.body);
        if (decoded is! Map<String, dynamic>) return;
        final status = decoded['status']?.toString() ?? 'waiting';

        if (status == 'approved') {
          _stopQrPolling();
          await _handleQrApproved(sessionId, challenge, decoded);
        } else if (status == 'rejected') {
          _stopQrPolling();
          unawaited(_deleteRtdbSession(sessionId));
          if (mounted) {
            setState(() {
              _qrStatusText = '교사 기기에서 연결 요청이 거절되었습니다.';
            });
          }
        }
      } catch (_) {
        // Ignore transient poll errors and retry on next 1.5s tick
      }
    });
  }

  Future<void> _handleQrApproved(
    String sessionId,
    String challenge,
    Map<String, dynamic> data,
  ) async {
    final accessToken = (data['accessToken'] ?? data['token'])?.toString().trim() ?? '';
    final receivedProof = data['proof']?.toString().trim() ?? '';

    if (accessToken.isEmpty || accessToken == 'web_qr_approved_token') {
      unawaited(_deleteRtdbSession(sessionId));
      if (mounted) {
        setState(() {
          _qrStatusText = '유효한 Google Drive 토큰이 포함되지 않아 차단되었습니다.';
        });
      }
      return;
    }

    if (receivedProof.isNotEmpty) {
      final expectedProof = sha256
          .convert(utf8.encode('$sessionId:$challenge:$accessToken:$_proofSalt'))
          .toString();
      if (receivedProof != expectedProof) {
        unawaited(_deleteRtdbSession(sessionId));
        if (mounted) {
          setState(() {
            _qrStatusText = '보안 서명(proof) 검증에 실패하여 승인이 차단되었습니다.';
          });
        }
        return;
      }
    }

    // One-time burn RTDB session node
    unawaited(_deleteRtdbSession(sessionId));

    final teacherName =
        (data['teacherName'] ?? data['teacher'] ?? '교사')?.toString();
    await widget.manager.syscalls
        .kvSet('sys-auth', 'class_drive_token', accessToken);
    await widget.manager.syscalls.ipcCall('sys-auth', 'setSession', {
      'cloudId': 'QR',
      'accessToken': accessToken,
      'teacherName': teacherName,
      'connectedAt': DateTime.now().millisecondsSinceEpoch,
    });

    if (!mounted) return;
    setState(() {
      _driveAccessToken = accessToken;
      _isConnected = true;
      _connectedCloudId = 'QR';
      _connectedTeacherName = teacherName;
      _qrStatusText = 'QR 1초 페어링 승인 완료! Google Drive 교안을 불러옵니다.';
    });

    await _loadFolderFiles(_selectedFolder, overrideToken: accessToken);
    if (!mounted) return;
    _showToast('QR 1초 페어링 완료! 교사의 Google Drive 파일을 불러왔습니다.', _green);
  }

  Future<void> _deleteRtdbSession(String sessionId) async {
    try {
      await http
          .delete(Uri.parse('$_passkeyRtdbBase/$sessionId.json'))
          .timeout(const Duration(seconds: 4));
    } catch (_) {}
  }

  // ─────────────────────────────────────────────────────────────
  // Class Mode: Real 6-Digit Stegano OTP Verification
  // ─────────────────────────────────────────────────────────────

  Future<void> _authenticateWithOtp() async {
    final code = _otpController.text.trim();
    if (code.length != 6 || int.tryParse(code) == null) {
      setState(() {
        _otpError = '6자리 숫자 Stegano OTP를 입력해 주세요.';
      });
      return;
    }

    setState(() {
      _isAuthenticating = true;
      _otpError = null;
    });

    try {
      final decoded = _decodeSteganoOtp(code);
      final cloudId = decoded.cloudId;
      final totp = decoded.totp;
      final bucket = decoded.minuteBucket;

      // Also notify kernel sys-auth session store
      await widget.manager.syscalls.ipcCall('sys-auth', 'setSession', {
        'cloudId': cloudId,
        'totp': totp,
        'minuteBucket': bucket,
        'connectedAt': DateTime.now().millisecondsSinceEpoch,
      });

      if (!mounted) return;
      setState(() {
        _isConnected = true;
        _connectedCloudId = cloudId;
        _connectedTotp = totp;
        _isAuthenticating = false;
      });

      await _loadFolderFiles(_selectedFolder);
      if (!mounted) return;
      _showToast(
        'Cloud #$cloudId (버킷 #$bucket) Stegano OTP 인증 완료!',
        _green,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isAuthenticating = false;
        _otpError = 'OTP 인증 실패: $e';
      });
    }
  }

  // ─────────────────────────────────────────────────────────────
  // Teacher Mode: Stegano OTP Issue & Token Dialog
  // ─────────────────────────────────────────────────────────────

  Future<void> _issueTeacherOtp() async {
    setState(() => _isIssuingOtp = true);
    try {
      final now = DateTime.now();
      final totp = ((now.minute * 137 + now.second * 53 + 1024) % 9000 + 1000)
          .toString();
      final cloudId = '${widget.manager.classNo}'.padLeft(2, '0');
      final encoded = _encodeSteganoOtp(cloudId: cloudId, totp: totp, time: now);

      if (!mounted) return;
      setState(() {
        _issuedOtp = encoded.code;
        _issuedBucket = encoded.minuteBucket;
        _isIssuingOtp = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _isIssuingOtp = false);
    }
  }

  Future<void> _showDriveTokenDialog() async {
    final controller = TextEditingController(text: _driveAccessToken ?? '');
    final saved = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _cardDark,
        title: const Text(
          'Google Drive OAuth 토큰 설정',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
        ),
        content: TextField(
          controller: controller,
          maxLines: 3,
          style: const TextStyle(color: _cyan, fontSize: 12.5, fontFamily: 'monospace'),
          decoration: InputDecoration(
            hintText: 'ya29.a0... Google Drive Access Token',
            hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.35)),
            filled: true,
            fillColor: _bgDark,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('취소', style: TextStyle(color: Colors.white70)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            style: ElevatedButton.styleFrom(
              backgroundColor: _cyan,
              foregroundColor: Colors.black,
            ),
            child: const Text('저장 후 불러오기', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    controller.dispose();

    if (saved == null || saved.isEmpty || !mounted) return;
    await widget.manager.syscalls
        .kvSet('sys-auth', 'teacher_drive_token', saved);
    setState(() => _driveAccessToken = saved);
    await _loadFolderFiles(_selectedFolder, overrideToken: saved);
  }

  // ─────────────────────────────────────────────────────────────
  // Launchers (Second-Layer Native OS Container)
  // ─────────────────────────────────────────────────────────────

  Future<void> _openPdfViewer({String? title, String? fileId}) async {
    final url = (fileId != null && fileId.isNotEmpty)
        ? 'https://drive.google.com/file/d/$fileId/view'
        : 'https://bdo.web.app/pdf-pen/';
    await widget.manager.syscalls.openModule('second-layer', {
      'url': url,
      'title': title ?? 'PDF · 판서 뷰어',
      'moduleId': 'pdf-pen',
      if (fileId != null && fileId.isNotEmpty) 'fileId': fileId,
    });
    if (mounted) _showToast('${title ?? 'PDF · 판서 뷰어'} 실행 요청됨', _cyan);
  }

  Future<void> _openTbpViewer({String? title, String? id}) async {
    await widget.manager.syscalls.ipcCall('sys-tbp', 'openTextbook', {
      'title': title ?? 'TBP 스마트 교과서',
      if (id != null && id.isNotEmpty) 'id': id,
    });
    if (mounted) _showToast('${title ?? 'TBP 스마트 교과서'} 실행 요청됨', _orange);
  }

  Future<void> _openPptOverlay() async {
    await widget.manager.syscalls
        .ipcCall('sys-ppt-overlay', 'startOverlay', {'type': 'ppt'});
    await widget.manager.syscalls.openModule('second-layer', {
      'url': 'https://bdo.web.app/overlay/',
      'title': 'PPT · HWP 오버레이',
      'moduleId': 'sys-ppt-overlay',
    });
    if (mounted) _showToast('PPT · HWP 오버레이가 활성화되었습니다.', _purple);
  }

  Future<void> _openCanvaLesson() async {
    await widget.manager.syscalls.openModule('second-layer', {
      'url': 'https://www.canva.com',
      'title': 'Canva 교안 열기',
      'moduleId': 'canva-lesson',
    });
    if (mounted) _showToast('Canva 수업 교안 뷰어를 열었습니다.', _cyan);
  }

  Future<void> _openHwpViewer({String? title, String? fileId, String? url}) async {
    final targetUrl = url ??
        ((fileId != null && fileId.isNotEmpty && !fileId.startsWith('tbp_'))
            ? 'https://drive.google.com/file/d/$fileId/view'
            : 'https://bdo.web.app/hwp-viewer/');
    await widget.manager.syscalls.ipcCall('sys-hwp', 'openHwp', {
      'title': title ?? 'HWPDock 한글 뷰어',
      'url': targetUrl,
      if (fileId != null && fileId.isNotEmpty) 'fileId': fileId,
    });
    if (mounted) _showToast('${title ?? 'HWPDock 한글 뷰어'} 실행 요청됨', _cyan);
  }

  Future<void> _openCloudFile(Map<String, dynamic> file) async {
    final name = file['name']?.toString() ?? '수업 자료';
    final id = file['id']?.toString().trim() ?? '';
    final explicitUrl = file['url']?.toString().trim();
    final isBuiltIn = file['isBuiltIn'] == true ||
        id.startsWith('tbp_') ||
        id.startsWith('sample_');
    final lower = name.toLowerCase();
    final driveUrl = (!isBuiltIn && id.isNotEmpty)
        ? 'https://drive.google.com/file/d/$id/view'
        : null;
    final resolvedUrl =
        (explicitUrl != null && explicitUrl.isNotEmpty) ? explicitUrl : driveUrl;

    if (lower.contains('canva')) {
      await _openCanvaLesson();
      return;
    }

    if (lower.endsWith('.tbp') || lower.endsWith('.tbs')) {
      await widget.manager.syscalls.ipcCall('sys-tbp', 'openTextbook', {
        'id': id.isNotEmpty ? id : 'tbp_kr_math_1',
        'title': name,
        'url': ?resolvedUrl,
      });
      if (mounted) _showToast('$name (TextBookDock · sys-tbp) 열기 완료', _purple);
      return;
    }

    if (lower.endsWith('.ppt') || lower.endsWith('.pptx')) {
      await widget.manager.syscalls
          .ipcCall('sys-ppt-overlay', 'startOverlay', {'type': 'ppt'});
      await widget.manager.syscalls.openModule('second-layer', {
        'url': resolvedUrl ?? 'https://bdo.web.app/overlay/',
        'title': name,
        'moduleId': 'sys-ppt-overlay',
      });
      if (mounted) _showToast('$name (PPT Overlay · sys-ppt-overlay) 열기 완료', _orange);
      return;
    }

    if (lower.endsWith('.hwp') || lower.endsWith('.hwpx')) {
      await _openHwpViewer(title: name, fileId: id, url: resolvedUrl);
      return;
    }

    if (lower.endsWith('.pdf')) {
      await widget.manager.syscalls.ipcCall('sys-pdf', 'openPdf', {
        'url': resolvedUrl ?? 'https://bdo.web.app/pdf-pen/',
        'title': name,
        if (id.isNotEmpty) 'fileId': id,
      });
      if (mounted) _showToast('$name (PDFDock · sys-pdf) 열기 완료', _cyan);
      return;
    }

    if (resolvedUrl != null) {
      await widget.manager.syscalls.openModule('second-layer', {
        'url': resolvedUrl,
        'title': name,
        'moduleId': 'second-layer',
      });
      if (mounted) _showToast('$name 열기 완료', _cyan);
      return;
    }

    await _openPdfViewer(title: name, fileId: id);
  }

  String _formatFileSize(dynamic rawSize) {
    final bytes = int.tryParse(rawSize?.toString() ?? '');
    if (bytes == null || bytes <= 0) return '';
    if (bytes < 1024) return '${bytes}B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)}KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)}MB';
  }

  void _showToast(String message, Color accent) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: const TextStyle(
            color: Colors.black,
            fontWeight: FontWeight.w700,
          ),
        ),
        backgroundColor: accent,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────
  // UI
  // ─────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final isTeacher = widget.mode == 'teacher';
    return Container(
      color: _bgDark,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(isTeacher),
            const SizedBox(height: 18),
            if (isTeacher) ...[
              _buildTeacherOtpAndCanvaRow(),
              const SizedBox(height: 18),
              _buildFolderBrowserSection(isTeacher: true),
            ] else ...[
              _buildClassQrAndOtpCard(),
              const SizedBox(height: 18),
              _buildQuickLaunchersSection(),
              const SizedBox(height: 18),
              _buildFolderBrowserSection(isTeacher: false),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(bool isTeacher) {
    final schoolLabel = widget.manager.schoolName.isNotEmpty
        ? widget.manager.schoolName
        : 'Bo-dock Smart School';
    final roomLabel = '${widget.manager.grade}학년 ${widget.manager.classNo}반';
    final activeConnected = isTeacher ? _usingLiveDrive : _isConnected;

    return BodockModuleHeader(
      moduleId: 'mod-cloud',
      title: isTeacher ? 'CloudDock · 교사용' : 'CloudDock',
      subtitle: '$schoolLabel · $roomLabel · clouddock.web.app/connect',
      badge: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: (activeConnected ? _green : _orange).withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: (activeConnected ? _green : _orange).withValues(alpha: 0.5),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.circle,
              size: 7,
              color: activeConnected ? _green : _orange,
            ),
            const SizedBox(width: 5),
            Text(
              isTeacher
                  ? (_usingLiveDrive ? 'Drive v3 실시간' : '교과서 · 로컬')
                  : (_isConnected
                      ? 'Cloud #${_connectedCloudId ?? 'QR'} 연결됨'
                      : 'QR · OTP 대기'),
              style: TextStyle(
                color: activeConnected ? _green : _orange,
                fontSize: 11,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
      trailing: [
        if (isTeacher)
          OutlinedButton.icon(
            onPressed: _showDriveTokenDialog,
            style: OutlinedButton.styleFrom(
              foregroundColor: _cyan,
              side: BorderSide(color: _cyan.withValues(alpha: 0.45)),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            ),
            icon: const Icon(Icons.key_rounded, size: 16),
            label: Text(
              _driveAccessToken != null ? '토큰 갱신' : 'Drive 토큰',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
      ],
    );
  }

  Widget _buildClassQrAndOtpCard() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: _cardDark,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _cyan.withValues(alpha: 0.32)),
        boxShadow: [
          BoxShadow(
            color: _cyan.withValues(alpha: 0.08),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final stacked = constraints.maxWidth < 680;
          final qrPane = _buildQrPane();
          final otpPane = _buildOtpInputPane();
          if (stacked) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                qrPane,
                const SizedBox(height: 16),
                otpPane,
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 5, child: qrPane),
              const SizedBox(width: 20),
              Expanded(flex: 6, child: otpPane),
            ],
          );
        },
      ),
    );
  }

  Widget _buildQrPane() {
    final qrImageUrl = _qrPairUrl != null
        ? 'https://api.qrserver.com/v1/create-qr-code/?size=200x200&data=${Uri.encodeComponent(_qrPairUrl!)}'
        : null;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _surfaceDark,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.qr_code_2_rounded, color: _cyan, size: 22),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Web QR 1초 연결 (RTDB)',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              IconButton(
                onPressed: _isCreatingQr ? null : _initQrSession,
                tooltip: 'QR 세션 새로고침',
                icon: const Icon(Icons.refresh_rounded, color: _cyan, size: 20),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Center(
            child: Container(
              width: 156,
              height: 156,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: _cyan, width: 2.5),
              ),
              child: _isCreatingQr || qrImageUrl == null
                  ? const Center(
                      child: CircularProgressIndicator(color: _bgDark),
                    )
                  : Image.network(
                      qrImageUrl,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => const Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.qr_code_scanner_rounded,
                              size: 74, color: _bgDark),
                          SizedBox(height: 4),
                          Text(
                            'boardest-cloud-connect',
                            style: TextStyle(
                              color: _bgDark,
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            _qrStatusText,
            style: TextStyle(
              color: _isConnected ? _green : _cyan,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            _qrSessionId != null
                ? '세션: $_qrSessionId · c=${_qrChallenge?.substring(0, 8) ?? ''}'
                : '모바일 QR 페어링 세션 준비 중...',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.65),
              fontSize: 11.5,
              fontFamily: 'monospace',
            ),
          ),
          if (_qrPairUrl != null) ...[
            const SizedBox(height: 6),
            SelectableText(
              _qrPairUrl!,
              maxLines: 2,
              style: TextStyle(
                color: _cyan.withValues(alpha: 0.78),
                fontSize: 10.5,
                fontFamily: 'monospace',
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: _qrPairUrl!));
                    if (mounted) _showToast('QR 페어링 URL 복사됨', _cyan);
                  },
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white70,
                    side: BorderSide(color: Colors.white.withValues(alpha: 0.2)),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  ),
                  icon: const Icon(Icons.copy_rounded, size: 14),
                  label: const Text('URL 복사', style: TextStyle(fontSize: 11.5)),
                ),
                OutlinedButton.icon(
                  onPressed: () async {
                    await widget.manager.syscalls.openModule('second-layer', {
                      'url': _qrPairUrl!,
                      'title': 'Boardest QR 1초 연결',
                      'moduleId': 'qr-pair',
                    });
                  },
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _cyan,
                    side: BorderSide(color: _cyan.withValues(alpha: 0.45)),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  ),
                  icon: const Icon(Icons.open_in_new_rounded, size: 14),
                  label: const Text('브라우저 열기', style: TextStyle(fontSize: 11.5)),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildOtpInputPane() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _surfaceDark,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _purple.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.vpn_key_rounded, color: _purple, size: 20),
              SizedBox(width: 8),
              Text(
                '6자리 Stegano OTP 입력',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 15.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '교사용 클라우드에서 발급한 6자리 Stegano OTP (m = minute % 5 셔플)를 입력하면 즉시 교안이 열립니다.',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.62),
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _otpController,
            maxLength: 6,
            keyboardType: TextInputType.number,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: _cyan,
              fontSize: 26,
              fontWeight: FontWeight.w900,
              letterSpacing: 10,
            ),
            decoration: InputDecoration(
              counterText: '',
              hintText: '000000',
              hintStyle: TextStyle(
                color: Colors.white.withValues(alpha: 0.2),
                letterSpacing: 10,
              ),
              filled: true,
              fillColor: _bgDark,
              contentPadding: const EdgeInsets.symmetric(vertical: 14),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.14)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: _cyan, width: 2),
              ),
            ),
            onSubmitted: (_) => _authenticateWithOtp(),
          ),
          if (_otpError != null) ...[
            const SizedBox(height: 8),
            Text(
              _otpError!,
              style: const TextStyle(color: _orange, fontSize: 12),
            ),
          ],
          if (_isConnected) ...[
            const SizedBox(height: 8),
            Text(
              _connectedTeacherName != null
                  ? '인증됨 · $_connectedTeacherName (${_usingLiveDrive ? 'Drive v3' : 'Cloud'})'
                  : '인증됨 · Cloud ID: ${_connectedCloudId ?? '-'} / TOTP: ${_connectedTotp ?? '-'}',
              style: const TextStyle(
                color: _green,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _isAuthenticating ? null : _authenticateWithOtp,
              style: ElevatedButton.styleFrom(
                backgroundColor: _cyan,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: _isAuthenticating
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.black,
                      ),
                    )
                  : const Icon(Icons.lock_open_rounded),
              label: const Text(
                '인증 후 교안 열기',
                style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuickLaunchersSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '빠른 수업 도구 런처',
          style: TextStyle(
            color: Colors.white,
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _buildLauncherCard(
              title: 'PDF · 판서 뷰어',
              subtitle: '수업 PDF 위에 실시간 판서 & 저장',
              icon: Icons.picture_as_pdf_rounded,
              color: _cyan,
              onTap: () => _openPdfViewer(),
            ),
            _buildLauncherCard(
              title: 'TBP 스마트 교과서',
              subtitle: 'TextBook Pro 인터랙티브 교과서',
              icon: Icons.auto_stories_rounded,
              color: _orange,
              onTap: () => _openTbpViewer(),
            ),
            _buildLauncherCard(
              title: 'PPT · HWP 오버레이',
              subtitle: '프레젠테이션·한글 위 투명 판서',
              icon: Icons.layers_rounded,
              color: _purple,
              onTap: _openPptOverlay,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildLauncherCard({
    required String title,
    required String subtitle,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        width: 240,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: _cardDark,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: color.withValues(alpha: 0.32)),
        ),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: color, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.6),
                      fontSize: 11.5,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTeacherOtpAndCanvaRow() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final stacked = constraints.maxWidth < 680;
        final otpCard = Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: _cardDark,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: _cyan.withValues(alpha: 0.35)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.password_rounded, color: _cyan, size: 20),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      '교실 전송용 6자리 Stegano OTP 발급',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _isIssuingOtp ? null : _issueTeacherOtp,
                    icon: const Icon(Icons.refresh_rounded,
                        size: 16, color: _cyan),
                    label: const Text('재발급', style: TextStyle(color: _cyan)),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 14),
                decoration: BoxDecoration(
                  color: _bgDark,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: _cyan.withValues(alpha: 0.25)),
                ),
                child: Column(
                  children: [
                    Text(
                      _issuedOtp ?? '------',
                      style: const TextStyle(
                        color: _cyan,
                        fontSize: 32,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 8,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Stegano 버킷 #${_issuedBucket ?? 0} (m = minute % 5) · 교실 전자칠판에 입력',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.6),
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );

        final canvaCard = Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: _cardDark,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: _purple.withValues(alpha: 0.38)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.palette_rounded, color: _purple, size: 20),
                  SizedBox(width: 8),
                  Text(
                    'Canva 교안 열기',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'Canva 프레젠테이션을 Bo-dock Second-Layer 네이티브 브라우저 컨테이너로 바로 열어 수업 자료로 활용합니다.',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.65),
                  fontSize: 12.5,
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: _openCanvaLesson,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _purple,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.open_in_new_rounded, size: 18),
                  label: const Text(
                    'Canva 교안 열기',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        );

        if (stacked) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              otpCard,
              const SizedBox(height: 14),
              canvaCard,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(flex: 6, child: otpCard),
            const SizedBox(width: 16),
            Expanded(flex: 5, child: canvaCard),
          ],
        );
      },
    );
  }

  Widget _buildFolderBrowserSection({required bool isTeacher}) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _surfaceDark,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: (_usingLiveDrive ? _green : Colors.white)
              .withValues(alpha: _usingLiveDrive ? 0.32 : 0.08),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.folder_open_rounded,
                color: _usingLiveDrive ? _green : _cyan,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isTeacher
                      ? 'Google Drive 수업 보관함'
                      : '연결된 교사 Google Drive (Cloud #${_connectedCloudId ?? 'QR'})',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              IconButton(
                onPressed: _isLoadingFiles
                    ? null
                    : () => _loadFolderFiles(_selectedFolder),
                tooltip: '파일 목록 새로고침',
                icon: const Icon(Icons.refresh_rounded, color: _cyan, size: 20),
              ),
            ],
          ),
          if (_driveStatusNote != null) ...[
            const SizedBox(height: 4),
            Text(
              _driveStatusNote!,
              style: TextStyle(
                color: _usingLiveDrive
                    ? _green
                    : Colors.white.withValues(alpha: 0.58),
                fontSize: 11.5,
              ),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: _folders.map((f) {
              final selected = _selectedFolder == f.id;
              return ChoiceChip(
                selected: selected,
                onSelected: (_) => _loadFolderFiles(f.id),
                backgroundColor: _cardDark,
                selectedColor: f.color.withValues(alpha: 0.22),
                side: BorderSide(
                  color: selected
                      ? f.color
                      : Colors.white.withValues(alpha: 0.12),
                ),
                avatar: Icon(f.icon, size: 17, color: f.color),
                label: Text(
                  f.label,
                  style: TextStyle(
                    color: selected ? Colors.white : Colors.white70,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 16),
          _buildFileList(),
        ],
      ),
    );
  }

  Widget _buildFileList() {
    if (_isLoadingFiles) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 28),
        child: Center(child: CircularProgressIndicator(color: _cyan)),
      );
    }
    if (_files.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: _cardDark,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Center(
          child: Text(
            '$_selectedFolder 폴더에 표시할 파일이 없습니다.',
            style: TextStyle(color: Colors.white.withValues(alpha: 0.6)),
          ),
        ),
      );
    }

    return Column(
      children: _files.map((file) {
        final name = file['name']?.toString() ?? '이름 없는 파일';
        final mime = file['mimeType']?.toString() ?? 'document';
        final sizeStr = _formatFileSize(file['size']);
        final modTime = file['modifiedTime']?.toString() ?? '';
        final shortTime = modTime.length >= 10 ? modTime.substring(0, 10) : modTime;
        final subtitleParts = [
          mime,
          if (sizeStr.isNotEmpty) sizeStr,
          if (shortTime.isNotEmpty) shortTime,
        ];

        final isTbp = name.toLowerCase().endsWith('.tbp');
        final isCanva = name.toLowerCase().contains('canva');
        final accent = isTbp ? _orange : (isCanva ? _purple : _cyan);
        final icon = isTbp
            ? Icons.menu_book_rounded
            : (isCanva
                ? Icons.slideshow_rounded
                : Icons.picture_as_pdf_rounded);

        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          decoration: BoxDecoration(
            color: _cardDark,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
          ),
          child: ListTile(
            onTap: () => _openCloudFile(file),
            leading: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: accent, size: 22),
            ),
            title: Text(
              name,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
            subtitle: Text(
              subtitleParts.join(' · '),
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.52),
                fontSize: 11.5,
              ),
            ),
            trailing: ElevatedButton(
              onPressed: () => _openCloudFile(file),
              style: ElevatedButton.styleFrom(
                backgroundColor: accent.withValues(alpha: 0.18),
                foregroundColor: accent,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: BorderSide(color: accent.withValues(alpha: 0.45)),
                ),
              ),
              child: const Text('열기',
                  style: TextStyle(fontWeight: FontWeight.w700)),
            ),
          ),
        );
      }).toList(),
    );
  }
}
