<?php
/**
 * Endpoint: daftarkan atau perbarui device siswa setelah login.
 * Dipanggil Flutter app tepat setelah login berhasil.
 *
 * POST body (JSON): { token, device_id, platform, model }
 *   - token     : Moodle webservice token (wajib)
 *   - device_id : ID unik perangkat, alphanumeric + titik/dash/underscore, maks 128 karakter (wajib)
 *   - platform  : 'android' atau 'ios', default 'android'
 *   - model     : nama model perangkat, dipotong maks 100 karakter
 *
 * Response (device tidak diblokir):
 *   { "success": true, "device_blocked": false }
 * Response (device diblokir):
 *   { "success": true, "device_blocked": true, "block_reason": "<alasan>" }
 * Response error:
 *   { "success": false, "message": "Server error" }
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
    echo json_encode(['success' => false, 'message' => 'Method not allowed']);
    exit;
}

$body     = json_decode(file_get_contents('php://input'), true) ?: [];
$token    = trim((string)($body['token']     ?? ''));
$deviceId = trim((string)($body['device_id'] ?? ''));
$platform = trim((string)($body['platform']  ?? 'android'));
$model    = trim((string)($body['model']     ?? ''));
$appVersion = trim((string)($body['app_version'] ?? ''));
$appBuild   = (int)($body['app_build'] ?? 0);

if ($token === '') {
    http_response_code(400);
    echo json_encode(['success' => false, 'message' => 'Parameter tidak lengkap']);
    exit;
}

// Validasi format device_id: alphanumeric, titik, dash, underscore; maks 128 karakter (mendukung Android Build.ID)
if (!dosman_is_valid_device_id_format($deviceId)) {
    http_response_code(400);
    echo json_encode(['success' => false, 'message' => 'Format device_id tidak valid']);
    exit;
}

// Normalisasi platform
if (!in_array($platform, ['android', 'ios'], true)) {
    $platform = 'android';
}

// Potong model & app_version sesuai batas kolom DB
$model      = mb_substr($model, 0, 100);
$appVersion = mb_substr($appVersion, 0, 32);
$appBuild   = max(0, $appBuild);
$storedAppVersion = ($appVersion !== '') ? $appVersion : (($appBuild > 0) ? ('build-' . $appBuild) : 'legacy');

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

    // Validasi token → ambil userid
    $stmtTok = $pdo->prepare(
        "SELECT userid FROM {$prefix}external_tokens
          WHERE token = ?
            AND (validuntil = 0 OR validuntil > UNIX_TIMESTAMP())
          LIMIT 1"
    );
    $stmtTok->execute([$token]);
    $userid = (int)($stmtTok->fetchColumn() ?: 0);

    if ($userid <= 0) {
        http_response_code(401);
        echo json_encode(['success' => false, 'message' => 'Token tidak valid']);
        exit;
    }

    $now = time();
    $sigCheck  = dosman_verify_app_signature('register_device', $token, null, $now);
    $guardMode = dosman_get_strict_app_guard_mode($pdo, $prefix);
    if ($guardMode === 'enforce' && !$sigCheck['valid'] && !dosman_is_protected_user($pdo, $prefix, $userid)) {
        $isTsExpired = ($sigCheck['reason'] === 'timestamp_expired');
        echo json_encode([
            'success'           => true,
            'device_blocked'    => false,
            'update_required'   => true,
            'timestamp_expired' => $isTsExpired,
            'sig_reason'        => $sigCheck['reason'],
            'server_time'       => $now,
            'block_reason'      => $isTsExpired
                ? 'Waktu perangkat tidak sinkron dengan server. Aktifkan Tanggal & Waktu Otomatis lalu coba login kembali.'
                : 'Aplikasi tidak terverifikasi. Wajib gunakan EXAM DOSMAN resmi versi terbaru.',
        ]);
        exit;
    }
    $storageDeviceId = dosman_normalize_storage_device_id($deviceId, $userid);

    // Ambil last_seen device terdahulu sebelum di-update agar validasi jatah 1x login
    // ulang pasca-unsuspend tetap akurat.
    $stmtPrevSeen = $pdo->prepare(
        "SELECT COALESCE(MAX(last_seen), 0)
           FROM {$prefix}local_dosman_ujian_devices
          WHERE userid = ?"
    );
    $stmtPrevSeen->execute([$userid]);
    $maxPrevLastSeen = (int)($stmtPrevSeen->fetchColumn() ?: 0);

    // Cek apakah device_id sudah ada di tabel
    $stmtCheck = $pdo->prepare(
        "SELECT status FROM {$prefix}local_dosman_ujian_devices
          WHERE device_id = ?
          LIMIT 1"
    );
    $stmtCheck->execute([$storageDeviceId]);
    $existingStatus = $stmtCheck->fetchColumn();

    if ($existingStatus === false) {
        // Belum ada → INSERT baru dengan status='active'
        $pdo->prepare(
            "INSERT INTO {$prefix}local_dosman_ujian_devices
                (device_id, userid, platform, model, app_version, app_build, status, registered_at, last_seen)
             VALUES (?, ?, ?, ?, ?, ?, 'active', ?, ?)"
        )->execute([$storageDeviceId, $userid, $platform, $model, $storedAppVersion, $appBuild, $now, $now]);
    } else {
        // Sudah ada → UPDATE userid, platform, model, app_version, app_build, last_seen
        // Jangan ubah status jika sedang diblokir
        $pdo->prepare(
            "UPDATE {$prefix}local_dosman_ujian_devices
                SET userid      = ?,
                    platform    = ?,
                    model       = ?,
                    app_version = ?,
                    app_build   = ?,
                    last_seen   = ?
              WHERE device_id = ?"
        )->execute([$userid, $platform, $model, $storedAppVersion, $appBuild, $now, $storageDeviceId]);
    }

    // Sinkronkan versi & kehadiran aplikasi ke tabel appstatus segera (sebelum cek minBuild)
    // agar dashboard & access rule langsung memiliki status sesi + sig_verified yang segar
    // meskipun app_ping pertama belum selesai (mencegah race condition login -> langsung kuis).
    $clientIp  = trim((string)($_SERVER['REMOTE_ADDR'] ?? ''));
    $sigVal    = $sigCheck['valid'] ? 1 : 0;
    $hasSigCol = dosman_pdo_has_column($pdo, "{$prefix}local_dosman_ujian_appstatus", 'sig_verified');
    $stmtCurApp = $pdo->prepare(
        "SELECT lock_status FROM {$prefix}local_dosman_ujian_appstatus WHERE userid = ? LIMIT 1"
    );
    $stmtCurApp->execute([$userid]);
    $curAppLock = $stmtCurApp->fetchColumn();
    if ($curAppLock === false) {
        if ($hasSigCol) {
            $pdo->prepare(
                "INSERT INTO {$prefix}local_dosman_ujian_appstatus
                    (userid, lastping, ipaddress, lock_status, current_quizid, platform, app_version, app_build, sig_verified)
                 VALUES (?, ?, ?, 1, 0, ?, ?, ?, ?)"
            )->execute([$userid, $now, $clientIp, $platform, $storedAppVersion, $appBuild, $sigVal]);
        } else {
            $pdo->prepare(
                "INSERT INTO {$prefix}local_dosman_ujian_appstatus
                    (userid, lastping, ipaddress, lock_status, current_quizid, platform, app_version, app_build)
                 VALUES (?, ?, ?, 1, 0, ?, ?, ?)"
            )->execute([$userid, $now, $clientIp, $platform, $storedAppVersion, $appBuild]);
        }
    } else {
        $nextAppLock = in_array((int)$curAppLock, [2, 3], true) ? (int)$curAppLock : 1;
        if ($hasSigCol) {
            $pdo->prepare(
                "UPDATE {$prefix}local_dosman_ujian_appstatus
                    SET lastping = ?, ipaddress = ?, lock_status = ?, platform = ?,
                        app_version = ?, app_build = ?, sig_verified = ?
                  WHERE userid = ?"
            )->execute([$now, $clientIp, $nextAppLock, $platform, $storedAppVersion, $appBuild, $sigVal, $userid]);
        } else {
            $pdo->prepare(
                "UPDATE {$prefix}local_dosman_ujian_appstatus
                    SET lastping = ?, ipaddress = ?, lock_status = ?, platform = ?,
                        app_version = ?, app_build = ?
                  WHERE userid = ?"
            )->execute([$now, $clientIp, $nextAppLock, $platform, $storedAppVersion, $appBuild, $userid]);
        }
    }

    // Setelah upsert: pastikan akun reviewer tidak pernah terkena blokir perangkat
    $stmtUser = $pdo->prepare("SELECT username FROM {$prefix}user WHERE id = ? LIMIT 1");
    $stmtUser->execute([$userid]);
    $uname = strtolower(trim((string)$stmtUser->fetchColumn()));
    if (dosman_is_reviewer_username($uname)) {
        $pdo->prepare(
            "UPDATE {$prefix}local_dosman_ujian_devices
                SET status = 'active', block_reason = NULL, blocked_at = NULL
              WHERE device_id = ?"
        )->execute([$storageDeviceId]);
        echo json_encode([
            'success'         => true,
            'device_blocked'  => false,
            'update_required' => false,
            'server_time'     => $now,
        ]);
        exit;
    }

    // Penegakan mode akses jaringan (Lokal / Offline Saja vs Lokal & Online)
    // Diterapkan sebelum min_build agar langsung berlaku untuk semua versi aplikasi yang sudah beredar.
    // Guru, Proktor, Admin, dan Reviewer selalu dikecualikan.
    $netPolicy = dosman_get_network_access_policy($pdo, $prefix);
    if ($netPolicy['mode'] === 'local_only'
        && !dosman_is_teacher_or_admin_pdo($pdo, $prefix, $userid)
        && !dosman_is_local_school_ip($clientIp, $netPolicy['allowed_cidrs'])) {
        echo json_encode([
            'success'            => true,
            'device_blocked'     => true,
            'update_required'    => true,
            'network_restricted' => true,
            'client_ip'          => $clientIp,
            'block_reason'       => "Akses ujian saat ini dikunci khusus jaringan lokal sekolah (Wi-Fi EXAM DOSMAN / Offline).\n\nMatikan data seluler, sambungkan HP ke Wi-Fi EXAM DOSMAN, lalu login kembali. (IP Anda: {$clientIp})",
            'blocked_at'         => $now,
        ]);
        exit;
    }

    // Penegakan versi minimum aplikasi Android & iOS (opsional, dikontrol via plugin settings)
    // Tidak mengubah status perangkat di DB sehingga langsung bisa login begitu siswa update dari Store.
    $stmtCfg = $pdo->prepare(
        "SELECT name, value FROM {$prefix}config_plugins
          WHERE plugin = 'local_dosman_ujian'
            AND name IN ('min_android_build', 'android_download_url', 'min_ios_build', 'ios_download_url')"
    );
    $stmtCfg->execute();
    $pluginCfg = [];
    while ($rowCfg = $stmtCfg->fetch(PDO::FETCH_ASSOC)) {
        $pluginCfg[$rowCfg['name']] = (string)$rowCfg['value'];
    }

    if ($platform === 'ios') {
        $minBuild    = (int)($pluginCfg['min_ios_build'] ?? 0);
        $downloadUrl = trim((string)($pluginCfg['ios_download_url'] ?? ''));
        if ($downloadUrl === '') {
            $downloadUrl = 'https://apps.apple.com/id/app/exam-dosman/id6823572758';
        }
        $storeLabel = 'App Store';
    } else {
        $minBuild    = (int)($pluginCfg['min_android_build'] ?? 0);
        $downloadUrl = trim((string)($pluginCfg['android_download_url'] ?? ''));
        if ($downloadUrl === '') {
            $downloadUrl = 'https://play.google.com/store/apps/details?id=com.dosman.dosman_ujian';
        }
        $storeLabel = 'Google Play Store';
    }

    if ($minBuild > 0 && $appBuild < $minBuild) {
        $verInfo = $appVersion !== '' ? " (versi Anda: v{$appVersion} / build {$appBuild})" : ' (versi lama)';
        $reason  = "Aplikasi EXAM DOSMAN{$verInfo} tidak lagi didukung. Wajib update ke versi terbaru (build {$minBuild}+) melalui {$storeLabel} sebelum mengikuti ujian:\n\n{$downloadUrl}";
        echo json_encode([
            'success'         => true,
            'device_blocked'  => true,
            'update_required' => true,
            'min_build'       => $minBuild,
            'download_url'    => $downloadUrl,
            'block_reason'    => $reason,
            'blocked_at'      => $now,
        ]);
        exit;
    }

    // Setelah upsert: baca status terkini untuk cek blokir
    $stmtFinal = $pdo->prepare(
        "SELECT status, block_reason, blocked_at
           FROM {$prefix}local_dosman_ujian_devices
          WHERE device_id = ?
          LIMIT 1"
    );
    $stmtFinal->execute([$storageDeviceId]);
    $finalRow = $stmtFinal->fetch(PDO::FETCH_ASSOC);

    if ($finalRow !== false && (string)$finalRow['status'] === 'blocked') {
        echo json_encode([
            'success'        => true,
            'device_blocked' => true,
            'block_reason'   => (string)($finalRow['block_reason'] ?? ''),
            'blocked_at'     => (int)($finalRow['blocked_at'] ?? 0),
        ]);
        exit;
    }

    // Deteksi keluar & login ulang di tengah kuis aktif (indikasi force-close/tutup paksa
    // aplikasi, terutama di iOS sebelum Apple AAC disetujui).
    if (!dosman_is_protected_user($pdo, $prefix, $userid)) {
        $activeAttempt     = dosman_get_active_quiz_attempt($pdo, $prefix, $userid, $now);
        $latestUnsuspendTs = dosman_get_latest_unsuspend_time($pdo, $prefix, $userid);
        if (dosman_should_suspend_mid_exam_relogin($activeAttempt, $maxPrevLastSeen, $latestUnsuspendTs, $now)) {
            $reason = 'Terdeteksi keluar & login ulang aplikasi saat ujian sedang berlangsung (indikasi tutup paksa aplikasi). Harap melapor ke pengawas ujian.';
            dosman_suspend_student_account(
                $pdo,
                $prefix,
                $userid,
                (int)$activeAttempt['quizid'],
                $reason,
                'server_relogin_guard',
                $platform
            );
            echo json_encode([
                'success'           => true,
                'device_blocked'    => true,
                'account_suspended' => true,
                'block_reason'      => $reason,
                'blocked_at'        => $now,
            ]);
            exit;
        }
    }

    echo json_encode([
        'success'        => true,
        'device_blocked' => false,
        'server_time'    => $now,
    ]);

} catch (Throwable $e) {
    http_response_code(500);
    echo json_encode(['success' => false, 'message' => 'Server error']);
}
