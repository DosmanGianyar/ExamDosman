<?php
/**
 * Endpoint: daftarkan/perbarui kehadiran siswa di appstatus saat login atau aktif.
 * Dipanggil Flutter app segera setelah login dan setiap 60 detik selama app terbuka.
 *
 * POST body (JSON): { token }
 * Response: { success: bool, lock_status: int }
 *   lock_status: 1=aktif, 2=diblokir, 3=dijeda
 *
 * Setelah ping valid: menjalankan pembersihan — siswa lock_status=1 dengan lastping
 * terlalu lama (tidak ada app_ping, dianggap keluar aplikasi) di-suspend otomatis.
 * Ambang waktu: lihat DOSMAN_UJIAN_STALE_APP_PING_SEC di stale_app_ping_suspend.inc.php
 *
 * @package    local_dosman_ujian
 * @license    http://www.gnu.org/copyleft/gpl.html GNU GPL v3 or later
 */

header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: no-store, no-cache');
header('Access-Control-Allow-Origin: *');
header('Access-Control-Allow-Methods: POST, OPTIONS');
header('Access-Control-Allow-Headers: Content-Type, X-Dosman-Ts, X-Dosman-Nonce, X-Dosman-Sig, X-Dosman-Ver');

require_once __DIR__ . '/device_id_helper.inc.php';
require_once __DIR__ . '/app_signature_helper.inc.php';

if ($_SERVER['REQUEST_METHOD'] === 'OPTIONS') { http_response_code(204); exit; }
if ($_SERVER['REQUEST_METHOD'] !== 'POST') {
    http_response_code(405);
    echo json_encode(['success' => false]);
    exit;
}

$body  = json_decode(file_get_contents('php://input'), true) ?: [];
$token = trim((string)($body['token'] ?? ''));

if ($token === '') {
    http_response_code(400);
    echo json_encode(['success' => false]);
    exit;
}

try {
    $configfile = __DIR__ . '/../../config.php';
    if (!is_readable($configfile)) throw new RuntimeException('config.php not found');

    $src = file_get_contents($configfile);
    $cfg = [];
    foreach (['dbtype', 'dbhost', 'dbname', 'dbuser', 'dbpass', 'prefix'] as $key) {
        if (preg_match('/\$CFG->' . $key . '\s*=\s*[\'"]([^\'"]*)[\'"]/', $src, $m)) {
            $cfg[$key] = $m[1];
        }
    }
    if (empty($cfg['dbname'])) throw new RuntimeException('DB config not parseable');

    $prefix = $cfg['prefix'] ?? 'mdl_';
    $dsn    = 'mysql:host=' . $cfg['dbhost'] . ';dbname=' . $cfg['dbname'] . ';charset=utf8mb4';
    $pdo    = new PDO($dsn, $cfg['dbuser'], $cfg['dbpass'], [
        PDO::ATTR_TIMEOUT => 3,
        PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
    ]);

    // Resolusi userid dari token siswa
    $stmtTok = $pdo->prepare(
        "SELECT userid FROM {$prefix}external_tokens
          WHERE token = ?
            AND (validuntil = 0 OR validuntil > UNIX_TIMESTAMP())
          LIMIT 1"
    );
    $stmtTok->execute([$token]);
    $userid = (int)($stmtTok->fetchColumn() ?: 0);

    if ($userid <= 0) {
        // Token tidak ditemukan — akun mungkin sudah disuspend dan tokennya dihapus
        http_response_code(401);
        echo json_encode(['success' => false, 'suspended' => true]);
        exit;
    }

    // Cek apakah akun Moodle sudah disuspend
    $stmtSusp = $pdo->prepare("SELECT suspended FROM {$prefix}user WHERE id = ? LIMIT 1");
    $stmtSusp->execute([$userid]);
    $isSuspended = (int)($stmtSusp->fetchColumn() ?: 0);
    if ($isSuspended) {
        echo json_encode(['success' => false, 'suspended' => true]);
        exit;
    }

    $now = time();
    $ip  = $_SERVER['REMOTE_ADDR'] ?? '';
    $sigCheck  = dosman_verify_app_signature('app_ping', $token, null, $now);
    $guardMode = dosman_get_strict_app_guard_mode($pdo, $prefix);
    if ($guardMode === 'enforce' && !$sigCheck['valid'] && !dosman_is_protected_user($pdo, $prefix, $userid)) {
        $isTsExpired = ($sigCheck['reason'] === 'timestamp_expired');
        http_response_code(403);
        echo json_encode([
            'success'           => false,
            'signature_invalid' => true,
            'timestamp_expired' => $isTsExpired,
            'sig_reason'        => $sigCheck['reason'],
            'server_time'       => $now,
            'message'           => $isTsExpired
                ? 'Waktu perangkat tidak sinkron dengan server.'
                : 'Tanda tangan aplikasi resmi tidak valid.',
        ]);
        exit;
    }
    $sigVal    = $sigCheck['valid'] ? 1 : 0;
    $hasSigCol = dosman_pdo_has_column($pdo, "{$prefix}local_dosman_ujian_appstatus", 'sig_verified');
    $quizId = (int)($body['quizid'] ?? 0);
    $platform = trim((string)($body['platform'] ?? ''));
    $appVersion = mb_substr(trim((string)($body['app_version'] ?? '')), 0, 32);
    $appBuild   = max(0, (int)($body['app_build'] ?? 0));
    if (empty($platform)) {
        $ua = $_SERVER['HTTP_USER_AGENT'] ?? '';
        if (stripos($ua, 'iPhone') !== false || stripos($ua, 'iPad') !== false || stripos($ua, 'Darwin') !== false || stripos($ua, 'CFNetwork') !== false) {
            $platform = 'ios';
        } else if (stripos($ua, 'Android') !== false) {
            $platform = 'android';
        } else {
            $platform = 'unknown';
        }
    }

    // Ambil lock_status, lastping, platform, current_quizid, dan versi app saat ini (jika ada)
    $sigSelect = $hasSigCol ? ', sig_verified' : '';
    $stmtCur = $pdo->prepare(
        "SELECT lock_status, lastping, platform, current_quizid, app_version, app_build{$sigSelect}
           FROM {$prefix}local_dosman_ujian_appstatus
          WHERE userid = ? LIMIT 1"
    );
    $stmtCur->execute([$userid]);
    $curRow = $stmtCur->fetch(PDO::FETCH_OBJ);

    // Fallback: jika ping tidak membawa app_version dan appstatus belum punya versi,
    // tarik versi terbaru dari tabel devices agar tetap tercatat di appstatus.
    if ($appVersion === '' && (!$curRow || empty($curRow->app_version))) {
        $stmtDevVer = $pdo->prepare(
            "SELECT app_version, app_build
               FROM {$prefix}local_dosman_ujian_devices
              WHERE userid = ?
                AND app_version IS NOT NULL
                AND app_version <> ''
              ORDER BY last_seen DESC, id DESC
              LIMIT 1"
        );
        $stmtDevVer->execute([$userid]);
        $devVerRow = $stmtDevVer->fetch(PDO::FETCH_OBJ);
        if ($devVerRow) {
            $appVersion = mb_substr(trim((string)$devVerRow->app_version), 0, 32);
            $appBuild   = max(0, (int)($devVerRow->app_build ?? 0));
        }
    }

    // Sinkronkan current_quizid satu pintu dengan attempt Moodle 'inprogress' yang masih aktif
    // (jangan percaya parameter quizid usang dari client / APK lama).
    $effectiveQuizId = dosman_get_active_quiz_id($pdo, $prefix, $userid, $now);

    if (!$curRow) {
        // Belum ada record → insert baru dengan lock_status = 1
        if ($hasSigCol) {
            $pdo->prepare(
                "INSERT INTO {$prefix}local_dosman_ujian_appstatus
                    (userid, lastping, ipaddress, lock_status, current_quizid, platform, app_version, app_build, sig_verified)
                 VALUES (?, ?, ?, 1, ?, ?, ?, ?, ?)"
            )->execute([$userid, $now, $ip, max(0, $effectiveQuizId), $platform, ($appVersion !== '' ? $appVersion : null), $appBuild, $sigVal]);
        } else {
            $pdo->prepare(
                "INSERT INTO {$prefix}local_dosman_ujian_appstatus
                    (userid, lastping, ipaddress, lock_status, current_quizid, platform, app_version, app_build)
                 VALUES (?, ?, ?, 1, ?, ?, ?, ?)"
            )->execute([$userid, $now, $ip, max(0, $effectiveQuizId), $platform, ($appVersion !== '' ? $appVersion : null), $appBuild]);
        }
        $finalStatus = 1;
    } else {
        $currentStatus = (int)$curRow->lock_status;
        $elapsedPing   = $now - (int)$curRow->lastping;
        $platChanged   = ($curRow->platform !== $platform);
        $quizChanged   = ((int)$curRow->current_quizid !== $effectiveQuizId);
        $curVer        = trim((string)($curRow->app_version ?? ''));
        $curBuild      = (int)($curRow->app_build ?? 0);
        $nextVer       = ($appVersion !== '') ? $appVersion : $curVer;
        $nextBuild     = ($appBuild > 0 || $appVersion !== '') ? $appBuild : $curBuild;
        $verChanged    = ($nextVer !== $curVer || $nextBuild !== $curBuild);
        $sigChanged    = $hasSigCol && ((int)($curRow->sig_verified ?? 0) !== $sigVal);

        if (in_array($currentStatus, [2, 3], true)) {
            // Diblokir atau dijeda — update bila interval >= 15s atau platform/quiz/versi berubah
            if ($elapsedPing >= 15 || $platChanged || $quizChanged || $verChanged || $sigChanged) {
                if ($hasSigCol) {
                    $pdo->prepare(
                        "UPDATE {$prefix}local_dosman_ujian_appstatus
                            SET lastping = ?, ipaddress = ?, platform = ?, current_quizid = ?,
                                app_version = ?, app_build = ?, sig_verified = ?
                          WHERE userid = ?"
                    )->execute([$now, $ip, $platform, $effectiveQuizId, ($nextVer !== '' ? $nextVer : null), $nextBuild, $sigVal, $userid]);
                } else {
                    $pdo->prepare(
                        "UPDATE {$prefix}local_dosman_ujian_appstatus
                            SET lastping = ?, ipaddress = ?, platform = ?, current_quizid = ?,
                                app_version = ?, app_build = ?
                          WHERE userid = ?"
                    )->execute([$now, $ip, $platform, $effectiveQuizId, ($nextVer !== '' ? $nextVer : null), $nextBuild, $userid]);
                }
            }
            $finalStatus = $currentStatus;
        } else {
            // Normal → set lock_status = 1 (aktif), selalu sinkronkan current_quizid & versi app
            if ($currentStatus !== 1 || $elapsedPing >= 15 || $platChanged || $quizChanged || $verChanged || $sigChanged) {
                if ($hasSigCol) {
                    $pdo->prepare(
                        "UPDATE {$prefix}local_dosman_ujian_appstatus
                            SET lastping = ?, ipaddress = ?, lock_status = 1, platform = ?, current_quizid = ?,
                                app_version = ?, app_build = ?, sig_verified = ?
                          WHERE userid = ?"
                    )->execute([$now, $ip, $platform, $effectiveQuizId, ($nextVer !== '' ? $nextVer : null), $nextBuild, $sigVal, $userid]);
                } else {
                    $pdo->prepare(
                        "UPDATE {$prefix}local_dosman_ujian_appstatus
                            SET lastping = ?, ipaddress = ?, lock_status = 1, platform = ?, current_quizid = ?,
                                app_version = ?, app_build = ?
                          WHERE userid = ?"
                    )->execute([$now, $ip, $platform, $effectiveQuizId, ($nextVer !== '' ? $nextVer : null), $nextBuild, $userid]);
                }
            }
            $finalStatus = 1;
        }
    }

    require_once __DIR__ . '/stale_app_ping_suspend.inc.php';
    dosman_ujian_suspend_stale_app_ping_users($pdo, $prefix, $now);

    // Cek pengumuman broadcast aktif dari pengawas
    $activeBroadcast = null;
    $stmtBc = $pdo->prepare(
        "SELECT value FROM {$prefix}config_plugins
          WHERE plugin = 'local_dosman_ujian' AND name = 'active_broadcast' LIMIT 1"
    );
    $stmtBc->execute();
    $rawBc = $stmtBc->fetchColumn();
    if ($rawBc) {
        $bcArr = json_decode($rawBc, true);
        if (!empty($bcArr) && ($bcArr['expires_at'] ?? 0) > $now) {
            $activeBroadcast = $bcArr;
        }
    }

    echo json_encode([
        'success'      => true,
        'lock_status'  => $finalStatus,
        'broadcast'    => $activeBroadcast,
        'server_time'  => $now,
        'sig_verified' => ($sigVal === 1),
    ]);

} catch (Throwable $e) {
    http_response_code(500);
    echo json_encode(['success' => false]);
}
