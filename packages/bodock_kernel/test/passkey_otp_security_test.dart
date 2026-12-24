import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Passkey & CloudDock OTP security hardening', () {
    test('buildCloudOtpSessionKey hashes 6-digit OTP without exposing raw digits', () {
      final key = BodockModuleManager.buildCloudOtpSessionKey('123456');
      expect(key, matches(RegExp(r'^otp_h_[0-9a-f]{24}$')));
      expect(key.contains('123456'), isFalse);
      expect(key, BodockModuleManager.buildCloudOtpSessionKey('123456'));
      expect(key, isNot(BodockModuleManager.buildCloudOtpSessionKey('654321')));
    });

    test('constantTimeEquals compares strings accurately', () {
      expect(BodockModuleManager.constantTimeEquals('abcdef', 'abcdef'), isTrue);
      expect(BodockModuleManager.constantTimeEquals('abcdef', 'abcdeg'), isFalse);
      expect(BodockModuleManager.constantTimeEquals('short', 'longer'), isFalse);
    });

    test('validateCloudOtpSessionPayload rejects unapproved, placeholder, expired, missing-TTL, tampered-proof, and cross-school payloads', () {
      const code = '482910';
      const token = 'ya29.valid-test-token';
      final sessionKey = BodockModuleManager.buildCloudOtpSessionKey(code);
      final proof = BodockModuleManager.computePasskeyProof(
        sessionId: sessionKey,
        challenge: code,
        accessToken: token,
      );
      const nowMs = 1700000000000;

      // 1. Valid payload passes
      final ok = BodockModuleManager.validateCloudOtpSessionPayload(
        code: code,
        sessionKey: sessionKey,
        expectedSchoolId: '7081508',
        nowMs: nowMs,
        data: <String, dynamic>{
          'status': 'approved',
          'accessToken': token,
          'proof': proof,
          'schoolId': '7081508',
          'expiresAt': nowMs + 60000,
        },
      );
      expect(ok.ok, isTrue);
      expect(ok.accessToken, token);
      expect(ok.burnSession, isTrue);

      // 2. Placeholder token rejected
      final placeholder = BodockModuleManager.validateCloudOtpSessionPayload(
        code: code,
        sessionKey: sessionKey,
        nowMs: nowMs,
        data: <String, dynamic>{
          'status': 'approved',
          'accessToken': 'web_qr_approved_token',
          'proof': proof,
          'expiresAt': nowMs + 60000,
        },
      );
      expect(placeholder.ok, isFalse);

      // 3. Non-approved status rejected
      final waiting = BodockModuleManager.validateCloudOtpSessionPayload(
        code: code,
        sessionKey: sessionKey,
        nowMs: nowMs,
        data: <String, dynamic>{
          'status': 'waiting',
          'accessToken': token,
          'proof': proof,
          'expiresAt': nowMs + 60000,
        },
      );
      expect(waiting.ok, isFalse);

      // 4. Missing expiresAt and timestamp rejected
      final noTtl = BodockModuleManager.validateCloudOtpSessionPayload(
        code: code,
        sessionKey: sessionKey,
        nowMs: nowMs,
        data: <String, dynamic>{
          'status': 'approved',
          'accessToken': token,
          'proof': proof,
        },
      );
      expect(noTtl.ok, isFalse);
      expect(noTtl.burnSession, isTrue);

      // 5. Expired expiresAt rejected
      final expired = BodockModuleManager.validateCloudOtpSessionPayload(
        code: code,
        sessionKey: sessionKey,
        nowMs: nowMs,
        data: <String, dynamic>{
          'status': 'approved',
          'accessToken': token,
          'proof': proof,
          'expiresAt': nowMs - 1,
        },
      );
      expect(expired.ok, isFalse);
      expect(expired.burnSession, isTrue);

      // 6. Expired timestamp fallback rejected
      final expiredTs = BodockModuleManager.validateCloudOtpSessionPayload(
        code: code,
        sessionKey: sessionKey,
        nowMs: nowMs,
        data: <String, dynamic>{
          'status': 'approved',
          'accessToken': token,
          'proof': proof,
          'timestamp': nowMs - 120001,
        },
      );
      expect(expiredTs.ok, isFalse);

      // 7. Missing or tampered proof rejected
      final badProof = BodockModuleManager.validateCloudOtpSessionPayload(
        code: code,
        sessionKey: sessionKey,
        nowMs: nowMs,
        data: <String, dynamic>{
          'status': 'approved',
          'accessToken': token,
          'proof': 'deadbeef',
          'expiresAt': nowMs + 60000,
        },
      );
      expect(badProof.ok, isFalse);
      expect(badProof.burnSession, isTrue);

      // 8. Cross-school mismatch rejected
      final wrongSchool = BodockModuleManager.validateCloudOtpSessionPayload(
        code: code,
        sessionKey: sessionKey,
        expectedSchoolId: '7081508',
        nowMs: nowMs,
        data: <String, dynamic>{
          'status': 'approved',
          'accessToken': token,
          'proof': proof,
          'schoolId': '9999999',
          'expiresAt': nowMs + 60000,
        },
      );
      expect(wrongSchool.ok, isFalse);
      expect(wrongSchool.burnSession, isTrue);
    });

    test('hosting/clouddock/connect/index.html enforces auth query, hashed OTP key, TTL, and no duplicate token field', () {
      final repoRoot = Directory.current.path.endsWith('bodock_kernel')
          ? Directory.current.parent.parent
          : Directory.current;
      final html = File('${repoRoot.path}/hosting/clouddock/connect/index.html')
          .readAsStringSync();

      expect(html, contains('async function buildRtdbSessionUrl(targetKey)'));
      expect(html, contains('getIdToken()'));
      expect(html, contains('async function buildOtpSessionKey(code)'));
      expect(html, contains('bodock_otp_v2:'));
      expect(html, contains('otp_h_'));
      expect(html, contains('expiresAt: nowMs + 120000'));
      expect(html.contains('`otp_\${code}`'), isFalse);
      expect(html.contains('otp: code,'), isFalse);
      expect(html.contains('token: signed.accessToken,'), isFalse);
    });
  });
}
