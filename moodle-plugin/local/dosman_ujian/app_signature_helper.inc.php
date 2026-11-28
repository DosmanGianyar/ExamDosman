<?php
/**
 * Helper penandatanganan & verifikasi kriptografis HMAC-SHA256
 * untuk memastikan permintaan berasal dari aplikasi resmi EXAM DOSMAN.
 *
 * Skema kanonik (identik dengan Kotlin ExamAppSigner & Swift AppDelegate):
 *   payload = "$ts|$nonce|$action|$tokenPrefix"
 *   sig     = hash_hmac('sha256', payload, secret) (lowercase hex 64 karakter)
 *
 * @package    local_dosman_ujian
 * @license    http://www.gnu.org/copyleft/gpl.html GNU GPL v3 or later
 */

declare(strict_types=1);

/**
 * Rekonstruksi secret HMAC bersama dari array XOR 0x5A (32 byte).
 */
function dosman_default_hmac_secret(): string {
    $masked = [
        30, 53, 41, 55, 59, 52, 31, 34, 59, 55, 121, 9, 23, 27, 20, 107,
        29, 51, 59, 52, 35, 59, 40, 26, 104, 106, 104, 108, 123, 18, 55, 57,
    ];
    $out = '';
    foreach ($masked as $b) {
        $out .= chr($b ^ 0x5A);
    }
    return $out;
}

/**
 * Hitung HMAC-SHA256 hex lowercase 64 karakter atas payload kanonik.
 */
function dosman_compute_app_signature(
    string $ts,
    string $nonce,
    string $action,
    string $token,
    ?string $secret = null
): string {
    $tokenPrefix = substr($token, 0, 16);
    $payload = $ts . '|' . $nonce . '|' . $action . '|' . $tokenPrefix;
    $key = ($secret !== null && $secret !== '') ? $secret : dosman_default_hmac_secret();
    return hash_hmac('sha256', $payload, $key);
}

/**
 * Ekstrak header X-Dosman-* dari array header / $_SERVER secara case-insensitive.
 */
function dosman_extract_signature_headers(?array $headers = null): array {
    $norm = [];
    if ($headers !== null) {
        foreach ($headers as $k => $v) {
            $norm[strtolower(str_replace('_', '-', (string)$k))] = trim((string)$v);
        }
    } else {
        foreach ($_SERVER as $k => $v) {
            $keyStr = (string)$k;
            if (strpos($keyStr, 'HTTP_') === 0) {
                $name = strtolower(str_replace('_', '-', substr($keyStr, 5)));
                $norm[$name] = trim((string)$v);
            } elseif (strpos($keyStr, 'REDIRECT_HTTP_') === 0) {
                $name = strtolower(str_replace('_', '-', substr($keyStr, 14)));
                if (!isset($norm[$name]) || $norm[$name] === '') {
                    $norm[$name] = trim((string)$v);
                }
            }
        }
        if (function_exists('getallheaders')) {
            foreach ((array)@getallheaders() as $k => $v) {
                $name = strtolower((string)$k);
                if (!isset($norm[$name]) || $norm[$name] === '') {
                    $norm[$name] = trim((string)$v);
                }
            }
        }
        if (function_exists('apache_request_headers')) {
            foreach ((array)@apache_request_headers() as $k => $v) {
                $name = strtolower((string)$k);
                if (!isset($norm[$name]) || $norm[$name] === '') {
                    $norm[$name] = trim((string)$v);
                }
            }
        }
    }

    return [
        'ts'    => $norm['x-dosman-ts'] ?? '',
        'nonce' => $norm['x-dosman-nonce'] ?? '',
        'sig'   => strtolower($norm['x-dosman-sig'] ?? ''),
        'ver'   => $norm['x-dosman-ver'] ?? '',
    ];
}

/**
 * Verifikasi header tanda tangan aplikasi resmi EXAM DOSMAN.
 *
 * @return array{valid:bool, present:bool, reason:string, ts:int, ver:string}
 */
function dosman_verify_app_signature(
    string $action,
    string $token,
    ?array $headers = null,
    ?int $now = null,
    ?string $secretOverride = null,
    int $maxSkewSec = 600
): array {
    $extracted = dosman_extract_signature_headers($headers);
    $tsStr = $extracted['ts'];
    $nonce = $extracted['nonce'];
    $sig   = $extracted['sig'];
    $ver   = $extracted['ver'];

    $present = ($tsStr !== '' || $nonce !== '' || $sig !== '');
    if ($tsStr === '' || $nonce === '' || $sig === '') {
        return ['valid' => false, 'present' => $present, 'reason' => 'missing_headers', 'ts' => 0, 'ver' => $ver];
    }
    if (!preg_match('/^\d{10,13}$/', $tsStr)) {
        return ['valid' => false, 'present' => true, 'reason' => 'invalid_timestamp', 'ts' => 0, 'ver' => $ver];
    }
    if (!preg_match('/^[a-f0-9]{16,64}$/i', $nonce)) {
        return ['valid' => false, 'present' => true, 'reason' => 'invalid_nonce', 'ts' => 0, 'ver' => $ver];
    }
    if (!preg_match('/^[a-f0-9]{64}$/', $sig)) {
        return ['valid' => false, 'present' => true, 'reason' => 'invalid_sig_format', 'ts' => 0, 'ver' => $ver];
    }

    $tsVal = (int)$tsStr;
    $nowTs = $now ?? time();
    if (abs($nowTs - $tsVal) > $maxSkewSec) {
        return ['valid' => false, 'present' => true, 'reason' => 'timestamp_expired', 'ts' => $tsVal, 'ver' => $ver];
    }

    $expected = dosman_compute_app_signature($tsStr, $nonce, $action, $token, $secretOverride);
    if (!hash_equals($expected, $sig)) {
        return ['valid' => false, 'present' => true, 'reason' => 'signature_mismatch', 'ts' => $tsVal, 'ver' => $ver];
    }

    return ['valid' => true, 'present' => true, 'reason' => 'ok', 'ts' => $tsVal, 'ver' => $ver];
}

/**
 * Cek aman apakah suatu kolom DB sudah ada (dengan cache per-request).
 */
function dosman_pdo_has_column(PDO $pdo, string $tableName, string $columnName): bool {
    static $cache = [];
    $key = $tableName . '.' . $columnName;
    if (isset($cache[$key])) {
        return $cache[$key];
    }
    try {
        $stmt = $pdo->prepare("SHOW COLUMNS FROM `{$tableName}` LIKE ?");
        $stmt->execute([$columnName]);
        $cache[$key] = ($stmt->fetch() !== false);
    } catch (Throwable $e) {
        $cache[$key] = false;
    }
    return $cache[$key];
}

/**
 * Baca kebijakan penegakan tanda tangan aplikasi: 'off', 'monitor', atau 'enforce'.
 */
function dosman_get_strict_app_guard_mode(PDO $pdo, string $prefix): string {
    try {
        $stmt = $pdo->prepare(
            "SELECT value FROM {$prefix}config_plugins
              WHERE plugin = 'local_dosman_ujian' AND name = 'strict_app_guard' LIMIT 1"
        );
        $stmt->execute();
        $val = strtolower(trim((string)($stmt->fetchColumn() ?: 'monitor')));
        if (in_array($val, ['off', 'monitor', 'enforce'], true)) {
            return $val;
        }
    } catch (Throwable $e) {
        // fallback aman saat transisi
    }
    return 'monitor';
}

/**
 * Evaluasi murni aturan akses kuis (`quizaccess_dosmanexam::prevent_access`) untuk mode guard.
 * Mengembalikan string pesan blokir jika ditolak, atau `null` jika diizinkan.
 *
 * Prinsip anti-lockout:
 * - Status eksplisit pengawas (`lock_status` 2=diblokir, 3=dijeda) tetap berlaku.
 * - Pada panggilan Web Service API mobile yang membawa tanda tangan HMAC live yang VALID,
 *   akses LANGSUNG DIIZINKAN meskipun `appRow` belum ada (login race) atau `lastping` sudah
 *   usang (>300 dtk akibat siswa bekerja semi-offline / Wi-Fi sempat putus).
 */
function dosman_evaluate_quiz_access_guard(
    string $guardMode,
    bool $isWsRequest,
    ?object $appRow,
    ?array $wsSigCheck,
    int $now,
    int $maxPingAgeSec = 300
): ?string {
    if ($guardMode !== 'enforce') {
        return null;
    }

    if ($appRow !== null) {
        $lockStatus = (int)($appRow->lock_status ?? 0);
        if ($lockStatus === 2) {
            return '⛔ Akses Ditolak — Akun Anda sedang diblokir dari pengawas. Hubungi proktor ujian.';
        }
        if ($lockStatus === 3) {
            return '⛔ Akses Ditolak — Ujian Anda sedang dijeda oleh pengawas. Tunggu hingga dilanjutkan kembali.';
        }
    }

    if ($isWsRequest) {
        if ($wsSigCheck !== null && !empty($wsSigCheck['valid'])) {
            return null;
        }
        if ($wsSigCheck !== null && ($wsSigCheck['reason'] ?? '') === 'timestamp_expired') {
            return '⛔ Akses Ditolak — Waktu perangkat tidak sinkron dengan server (DOSMAN_SIG_TS_EXPIRED:' . $now . '). Aktifkan Tanggal & Waktu Otomatis di pengaturan HP.';
        }
        return '⛔ Akses Ditolak — Tanda tangan kriptografis aplikasi tidak valid. Akses dari aplikasi/script tidak resmi diblokir.';
    }

    if ($appRow === null || (int)($appRow->lock_status ?? 0) !== 1 || (int)($appRow->lastping ?? 0) < ($now - $maxPingAgeSec)) {
        return '⛔ Akses Ditolak — Sesi aplikasi resmi EXAM DOSMAN tidak aktif. Buka ulang aplikasi resmi.';
    }
    if (property_exists($appRow, 'sig_verified') && (int)$appRow->sig_verified !== 1) {
        return '⛔ Akses Ditolak — Sesi aplikasi belum terverifikasi. Perbarui EXAM DOSMAN ke versi terbaru.';
    }

    return null;
}
