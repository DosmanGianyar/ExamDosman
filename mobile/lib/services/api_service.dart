// ===========================
// DOSMAN UJIAN - API Service
// Handles semua HTTP request ke Moodle REST API
// ===========================

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;
import '../config/app_config.dart';
import 'kiosk_controller.dart';

// ─── Custom Exceptions ───────────────────────────────────────────────────────

class TokenExpiredException implements Exception {
  final String message;
  TokenExpiredException([this.message = 'Token tidak valid atau sudah kedaluwarsa']);
  @override
  String toString() => message;
}

class ApiException implements Exception {
  final String message;
  final String? errorCode;
  ApiException(this.message, {this.errorCode});
  @override
  String toString() => message;
}

class NetworkException implements Exception {
  final String message;
  NetworkException([this.message = 'Tidak dapat terhubung ke server. Periksa koneksi internet.']);
  @override
  String toString() => message;
}

// ─── API Service ─────────────────────────────────────────────────────────────

class ApiService {
  static final ApiService _instance = ApiService._internal();
  factory ApiService() => _instance;
  ApiService._internal();

  // Singleton token — diset setelah login
  static String? _token;
  static String get moodleUrl => AppConfig.moodleUrl;

  static void setToken(String token) => _token = token;
  static void clearToken() => _token = null;
  static String? get currentToken => _token;

  // ─── Sinkronisasi Jam Server (Server Clock Offset) ─────────────────────────
  static int _serverClockOffsetSec = 0;
  static bool _hasServerClockSync = false;

  static int get serverClockOffsetSec => _serverClockOffsetSec;
  static bool get hasServerClockSync => _hasServerClockSync;
  static int get serverNowEpochSec =>
      (DateTime.now().millisecondsSinceEpoch ~/ 1000) + _serverClockOffsetSec;

  /// Hitung selisih detik antara waktu server (header HTTP `Date` RFC 1123)
  /// dan jam perangkat lokal agar countdown ujian kebal jam HP yang melambat/berubah.
  static void updateServerClockFromHeader(
    String? dateHeader, {
    DateTime? nowOverride,
  }) {
    if (dateHeader == null || dateHeader.trim().isEmpty) return;
    try {
      final serverUtc = HttpDate.parse(dateHeader.trim()).toUtc();
      final localNow = (nowOverride ?? DateTime.now()).toUtc();
      _serverClockOffsetSec =
          (serverUtc.millisecondsSinceEpoch ~/ 1000) -
              (localNow.millisecondsSinceEpoch ~/ 1000);
      _hasServerClockSync = true;
    } catch (_) {}
  }

  /// Sinkronkan selisih jam server dari nilai epoch detik (atau milidetik) server.
  static void updateServerClockFromEpoch(
    int serverEpochSec, {
    DateTime? nowOverride,
  }) {
    if (serverEpochSec <= 0) return;
    final normalizedEpochSec =
        serverEpochSec > 9999999999 ? (serverEpochSec ~/ 1000) : serverEpochSec;
    final localNow = (nowOverride ?? DateTime.now()).toUtc();
    _serverClockOffsetSec =
        normalizedEpochSec - (localNow.millisecondsSinceEpoch ~/ 1000);
    _hasServerClockSync = true;
  }

  /// Ekstrak timestamp server dari pesan penolakan clock-skew (`DOSMAN_SIG_TS_EXPIRED:<epoch>`).
  static int? extractClockSkewServerEpoch(String message) {
    final m = RegExp(r'DOSMAN_SIG_TS_EXPIRED:(\d{10,13})').firstMatch(message);
    if (m == null) return null;
    final parsed = int.tryParse(m.group(1)!);
    if (parsed == null || parsed <= 0) return null;
    return parsed > 9999999999 ? (parsed ~/ 1000) : parsed;
  }

  @visibleForTesting
  static void resetServerClockForTesting() {
    _serverClockOffsetSec = 0;
    _hasServerClockSync = false;
  }

  // ─── Login → ambil token ───────────────────────────────────────────────────

  /// Login ke Moodle dan kembalikan token.
  /// Menggunakan [serviceName] (moodle_mobile_app) — official Moodle mobile service,
  /// token dapat dibuat oleh semua Authenticated user tanpa perlu capability tambahan.
  static Future<String> loginGetToken(
    String username,
    String password, {
    String serviceName = AppConfig.serviceName,
  }) async {
    try {
      final uri = Uri.parse('$moodleUrl/login/token.php').replace(
        queryParameters: {
          'username': username,
          'password': password,
          'service':  serviceName,
        },
      );

      final response = await http
          .get(uri, headers: {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 20));

      updateServerClockFromHeader(response.headers['date']);

      if (response.statusCode != 200) {
        throw ApiException('Server error: ${response.statusCode}');
      }

      final data = json.decode(response.body) as Map<String, dynamic>;

      if (data['token'] != null) {
        final token = data['token'] as String;
        setToken(token);
        return token;
      }

      // error Moodle → terjemahkan ke pesan yang mudah dipahami siswa
      final raw = data['error'] as String? ?? '';
      final code = data['errorcode'] as String? ?? '';
      if (code == 'invalidlogin') {
        throw ApiException('Username atau password salah. Periksa kembali dan coba lagi.');
      }
      if (code == 'servicenotavailableatsite' || code == 'servicenotavailable') {
        throw ApiException('Layanan ujian tidak tersedia di server ini. Hubungi pengawas.');
      }
      throw ApiException(raw.isNotEmpty ? raw : 'Login gagal. Periksa username dan password.');
    } on TimeoutException {
      throw NetworkException('Koneksi ke server ujian timeout (lambat). Pastikan Wi-Fi sekolah terhubung stabil.');
    } on SocketException {
      throw NetworkException();
    } on ApiException {
      rethrow;
    } on FormatException {
      throw ApiException('Response tidak valid dari server.');
    } catch (e) {
      if (e is ApiException || e is NetworkException) rethrow;
      throw ApiException('Terjadi kesalahan: $e');
    }
  }

  // ─── Generic REST API call ─────────────────────────────────────────────────

  /// Panggil Moodle Web Service function dengan [wsfunction] dan [params].
  /// Otomatis menyertakan wstoken dan moodlewsrestformat=json.
  static Future<dynamic> call(
    String wsfunction,
    Map<String, dynamic> params, {
    String? token,
    bool retryOnClockSkew = true,
  }) async {
    final activeToken = token ?? _token;
    if (activeToken == null || activeToken.isEmpty) {
      throw TokenExpiredException('Belum login. Token tidak tersedia.');
    }

    // Konversi semua params ke String (REST API butuh query string)
    final queryParams = <String, String>{
      'wstoken':            activeToken,
      'wsfunction':         wsfunction,
      'moodlewsrestformat': 'json',
    };

    _flattenParams(params, queryParams);

    final uri = Uri.parse('$moodleUrl/webservice/rest/server.php')
        .replace(queryParameters: queryParams);

    try {
      final sigHeaders = await KioskController.instance.buildSignedRequestHeaders(
        action: 'ws_api',
        token: activeToken,
      );
      final response = await http
          .get(uri, headers: {
            'Accept': 'application/json',
            'User-Agent': AppConfig.examBrowserUserAgent,
            ...sigHeaders,
          })
          .timeout(const Duration(seconds: 20));

      updateServerClockFromHeader(response.headers['date']);

      if (response.statusCode != 200) {
        throw ApiException('HTTP Error: ${response.statusCode}');
      }

      // Moodle kadang mengembalikan HTML notice di depan JSON — bersihkan dulu
      final cleaned = _extractJson(response.body);
      final data = json.decode(cleaned);

      // Cek Moodle exception
      if (data is Map<String, dynamic> && data.containsKey('exception')) {
        final errorCode = data['errorcode'] as String?;
        final message   = data['message']   as String? ?? data['exception'] as String? ?? 'API Error';

        if (retryOnClockSkew && message.contains('DOSMAN_SIG_TS_EXPIRED')) {
          final serverEpoch = extractClockSkewServerEpoch(message);
          if (serverEpoch != null) {
            updateServerClockFromEpoch(serverEpoch);
          }
          return await call(
            wsfunction,
            params,
            token: token,
            retryOnClockSkew: false,
          );
        }

        if (errorCode == 'invalidtoken' || errorCode == 'accessdenied') {
          throw TokenExpiredException(message);
        }
        throw ApiException(message, errorCode: errorCode);
      }

      return data;
    } on TimeoutException {
      throw NetworkException('Koneksi ke server ujian timeout (lambat). Pastikan Wi-Fi sekolah terhubung stabil.');
    } on SocketException {
      throw NetworkException();
    } on TokenExpiredException {
      rethrow;
    } on ApiException {
      rethrow;
    } catch (e) {
      throw ApiException('Gagal memproses response: $e');
    }
  }

  /// Panggil Moodle REST Web Service menggunakan HTTP POST (cocok untuk payload besar seperti submit kuis).
  static Future<dynamic> callPost(
    String wsfunction,
    Map<String, dynamic> params, {
    String? token,
    Duration timeout = const Duration(seconds: 25),
    bool retryOnClockSkew = true,
  }) async {
    final activeToken = token ?? _token;
    if (activeToken == null || activeToken.isEmpty) {
      throw TokenExpiredException('Sesi belum login. Silakan login ulang.');
    }

    final formParams = <String, String>{
      'wstoken': activeToken,
      'wsfunction': wsfunction,
      'moodlewsrestformat': 'json',
    };
    _flattenParams(params, formParams);

    final uri = Uri.parse('$moodleUrl/webservice/rest/server.php');
    try {
      final sigHeaders = await KioskController.instance.buildSignedRequestHeaders(
        action: 'ws_api',
        token: activeToken,
      );
      final response = await http
          .post(
            uri,
            headers: {
              'Accept': 'application/json',
              'Content-Type': 'application/x-www-form-urlencoded',
              'User-Agent': AppConfig.examBrowserUserAgent,
              ...sigHeaders,
            },
            body: formParams,
          )
          .timeout(timeout);

      updateServerClockFromHeader(response.headers['date']);

      if (response.statusCode != 200) {
        throw ApiException('HTTP Error: ${response.statusCode}');
      }

      final cleaned = _extractJson(response.body);
      final data = json.decode(cleaned);
      if (data is Map<String, dynamic> && data.containsKey('exception')) {
        final errorCode = data['errorcode'] as String?;
        final message = data['message'] as String? ?? data['exception'] as String? ?? 'API Error';
        if (retryOnClockSkew && message.contains('DOSMAN_SIG_TS_EXPIRED')) {
          final serverEpoch = extractClockSkewServerEpoch(message);
          if (serverEpoch != null) {
            updateServerClockFromEpoch(serverEpoch);
          }
          return await callPost(
            wsfunction,
            params,
            token: token,
            timeout: timeout,
            retryOnClockSkew: false,
          );
        }
        if (errorCode == 'invalidtoken' || errorCode == 'accessdenied') {
          throw TokenExpiredException(message);
        }
        throw ApiException(message, errorCode: errorCode);
      }
      return data;
    } on TimeoutException {
      throw NetworkException('Koneksi ke server ujian timeout (lambat). Pastikan Wi-Fi sekolah terhubung stabil.');
    } on SocketException {
      throw NetworkException();
    } on TokenExpiredException {
      rethrow;
    } on ApiException {
      rethrow;
    } catch (e) {
      throw ApiException('Gagal memproses response: $e');
    }
  }

  // ─── Quiz Web Service API (Semi-Offline Android) ─────────────────────────

  /// Ambil daftar attempt user pada suatu quiz (termasuk yang masih inprogress).
  static Future<List<Map<String, dynamic>>> getUserQuizAttempts(
    int quizId,
    int userId,
  ) async {
    final data = await call('mod_quiz_get_user_attempts', {
      'quizid': quizId,
      'userid': userId,
      'status': 'all',
      'includepreviews': 0,
    });
    if (data is Map<String, dynamic>) {
      final list = data['attempts'] as List<dynamic>? ?? [];
      return list.whereType<Map<String, dynamic>>().toList();
    }
    return [];
  }

  /// Mulai attempt baru pada [quizId].
  static Future<Map<String, dynamic>> startQuizAttempt(
    int quizId, {
    String? quizPassword,
  }) async {
    final params = <String, dynamic>{'quizid': quizId};
    if (quizPassword != null && quizPassword.isNotEmpty) {
      params['preflightdata'] = [
        {'name': 'quizpassword', 'value': quizPassword},
      ];
    }
    final data = await callPost('mod_quiz_start_attempt', params);
    if (data is Map<String, dynamic> && data['attempt'] is Map<String, dynamic>) {
      return Map<String, dynamic>.from(data['attempt'] as Map);
    }
    throw ApiException('Gagal memulai sesi kuis di server.');
  }

  /// Ambil data soal pada satu halaman attempt ([page] dimulai dari 0).
  static Future<Map<String, dynamic>> getQuizAttemptData(
    int attemptId,
    int page, {
    String? quizPassword,
  }) async {
    final params = <String, dynamic>{
      'attemptid': attemptId,
      'page': page,
    };
    if (quizPassword != null && quizPassword.isNotEmpty) {
      params['preflightdata'] = [
        {'name': 'quizpassword', 'value': quizPassword},
      ];
    }
    final data = await callPost('mod_quiz_get_attempt_data', params);
    if (data is Map<String, dynamic>) {
      return data;
    }
    throw ApiException('Gagal mengunduh halaman soal $page.');
  }

  /// Kirim jawaban kuis (batch) dan selesaikan attempt jika [finishAttempt] = true.
  static Future<String> processQuizAttempt(
    int attemptId,
    List<Map<String, String>> answerData, {
    bool finishAttempt = true,
    bool timeUp = false,
    String? quizPassword,
  }) async {
    final params = <String, dynamic>{
      'attemptid': attemptId,
      'data': answerData,
      'finishattempt': finishAttempt ? 1 : 0,
      'timeup': timeUp ? 1 : 0,
    };
    if (quizPassword != null && quizPassword.isNotEmpty) {
      params['preflightdata'] = [
        {'name': 'quizpassword', 'value': quizPassword},
      ];
    }
    final data = await callPost(
      'mod_quiz_process_attempt',
      params,
      timeout: const Duration(seconds: 30),
    );
    if (data is Map<String, dynamic>) {
      return (data['state'] as String? ?? 'finished').toLowerCase();
    }
    throw ApiException('Respon server saat submit tidak valid.');
  }

  // ─── Core Moodle functions ─────────────────────────────────────────────────

  /// Verifikasi token dan ambil info user yang sedang login.
  /// Returns: {userid, fullname, siteurl, ...}
  static Future<Map<String, dynamic>> getSiteInfo({String? token}) async {
    final data = await call('core_webservice_get_site_info', {}, token: token);
    return data as Map<String, dynamic>;
  }

  /// Ambil daftar course yang diikuti oleh [userId].
  static Future<List<dynamic>> getCourses(int userId) async {
    var resolvedUserId = userId;

    // Beberapa sesi lama bisa tidak menyimpan userid dengan benar.
    // Fallback ke site_info agar call course tidak gagal diam-diam.
    if (resolvedUserId <= 0) {
      final siteInfo = await getSiteInfo();
      resolvedUserId = (siteInfo['userid'] as num?)?.toInt() ?? 0;
    }

    if (resolvedUserId > 0) {
      final data = await call('core_enrol_get_users_courses', {
        'userid': resolvedUserId,
      });

      if (data is List && data.isNotEmpty) {
        return data.where((c) {
          final id = _toInt(c['id']);
          return id > 1;
        }).toList();
      }
    }

    // Fallback untuk role siswa yang kadang hanya diizinkan endpoint timeline.
    try {
      final enrolled = await call(
        'core_course_get_enrolled_courses_by_timeline_classification',
        {
          'classification': 'all',
          'sort': 'fullname',
          'limit': 0,
          'offset': 0,
        },
      );

      if (enrolled is Map<String, dynamic>) {
        final courses = enrolled['courses'];
        if (courses is List && courses.isNotEmpty) {
          return courses.where((c) {
            final id = _toInt(c['id']);
            return id > 1;
          }).toList();
        }
      }
    } catch (_) {
      // lanjut ke fallback berikutnya
    }

    // Fallback: ambil semua course (perlu akses admin)
    final fallback = await call('core_course_get_courses', {});
    if (fallback is List) {
      return fallback.where((c) {
        final id = _toInt(c['id']);
        return id > 1;
      }).toList();
    }

    return [];
  }

  /// Ambil daftar quiz dalam satu [courseId].
  static Future<List<dynamic>> getQuizzes(int courseId) async {
    final data = await call('mod_quiz_get_quizzes_by_courses', {
      'courseids[0]': courseId,
    });

    if (data is Map<String, dynamic>) {
      final quizzes = data['quizzes'] as List<dynamic>? ?? [];
      if (quizzes.isNotEmpty) return quizzes;
    }

    // Fallback: parse quiz dari isi course jika endpoint quiz kosong.
    try {
      final contents = await call('core_course_get_contents', {
        'courseid': courseId,
      });
      if (contents is List) {
        final parsed = <Map<String, dynamic>>[];
        for (final section in contents) {
          if (section is! Map<String, dynamic>) continue;
          final modules = section['modules'];
          if (modules is! List) continue;
          for (final mod in modules) {
            if (mod is! Map<String, dynamic>) continue;
            final modName = mod['modname'] as String? ?? '';
            if (modName != 'quiz') continue;
            final cmid = _toInt(mod['id']);
            final quizId = _toInt(mod['instance']) != 0
                ? _toInt(mod['instance'])
                : cmid;
            parsed.add({
              'id': quizId,
              'coursemodule': cmid,
              'course': courseId,
              'name': mod['name'] as String? ?? 'Quiz',
              'intro': mod['description'] as String? ?? '',
              'visible': mod['visible'] ?? 1,
              'timeopen': 0,
              'timeclose': 0,
              'timelimit': 0,
              'attempts': 0,
              'gradepass': 0,
              'grade': 0,
            });
          }
        }
        return parsed;
      }
    } catch (_) {
      // biarkan return []
    }

    return [];
  }

  /// Ambil daftar quiz untuk banyak course sekaligus dalam 1 REST API call.
  static Future<List<Map<String, dynamic>>> getQuizzesForCourses(
    List<int> courseIds,
  ) async {
    if (courseIds.isEmpty) return [];
    final data = await call('mod_quiz_get_quizzes_by_courses', {
      'courseids': courseIds,
    });
    if (data is Map<String, dynamic>) {
      final quizzes = data['quizzes'] as List<dynamic>? ?? [];
      return quizzes.whereType<Map<String, dynamic>>().toList();
    }
    return [];
  }

  // ─── Helper: flatten nested params ────────────────────────────────────────

  /// Moodle REST API menggunakan query string flat.
  /// Konversi nested map/list menjadi 'key[0]', 'key[1]', dst.
  static void _flattenParams(
    Map<String, dynamic> params,
    Map<String, String> output, {
    String prefix = '',
  }) {
    params.forEach((key, value) {
      final flatKey = prefix.isEmpty ? key : '$prefix[$key]';
      if (value is Map<String, dynamic>) {
        _flattenParams(value, output, prefix: flatKey);
      } else if (value is List) {
        for (var i = 0; i < value.length; i++) {
          final listKey = '$flatKey[$i]';
          if (value[i] is Map<String, dynamic>) {
            _flattenParams(value[i] as Map<String, dynamic>, output, prefix: listKey);
          } else {
            output[listKey] = value[i].toString();
          }
        }
      } else {
        output[flatKey] = value.toString();
      }
    });
  }

  // ─── Helper: ekstrak JSON bersih ──────────────────────────────────────────

  /// Moodle kadang mengembalikan PHP notice/warning HTML di depan JSON.
  /// Fungsi ini mencari awal karakter { atau [ dan memotong string di sana.
  static String _extractJson(String raw) {
    raw = raw.trim();
    if (raw.isEmpty) return '{}';
    if (raw[0] == '{' || raw[0] == '[') return raw;

    final posObj = raw.indexOf('{');
    final posArr = raw.indexOf('[');

    int start;
    if (posObj == -1 && posArr == -1) return '{}';
    if (posObj == -1) {
      start = posArr;
    } else if (posArr == -1) {
      start = posObj;
    } else {
      start = posObj < posArr ? posObj : posArr;
    }

    return raw.substring(start);
  }

  static int _toInt(dynamic value) {
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value.trim()) ?? 0;
    return 0;
  }
}
