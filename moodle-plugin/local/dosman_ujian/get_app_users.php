<?php
/**
 * Endpoint: ambil semua siswa yang terdaftar di ujian Moodle (Grade X, XI, XII)
 * beserta status real-time aplikasi CBT (Android & iOS).
 *
 * GET  ?token=XXX  atau  ?apikey=XXX
 * Response: {
 *   users: [
 *     {
 *       userid, firstname, lastname, username, email, idnumber, department,
 *       grade, class_name, cohort_names, lock_status, lastping, is_online,
 *       ipaddress, current_quizid, quiz_name, client_type
 *     }
 *   ]
 * }
 *
 * @package    local_dosman_ujian
 * @license    http://www.gnu.org/copyleft/gpl.html GNU GPL v3 or later
 */

header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: no-store, no-cache');
header('Access-Control-Allow-Origin: *');

require_once __DIR__ . '/device_id_helper.inc.php';
require_once __DIR__ . '/app_signature_helper.inc.php';

$token  = trim((string)($_GET['token'] ?? ''));
$apiKey = trim((string)($_GET['apikey'] ?? ''));
$validApiKey = 'dosman-exam-sman1gianyar-2024';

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

    // Validasi otorisasi: token admin Moodle atau API Key
    $isAuthorized = false;
    if ($apiKey === $validApiKey) {
        $isAuthorized = true;
    } else if ($token !== '') {
        $st = $pdo->prepare(
            "SELECT userid FROM {$prefix}external_tokens
              WHERE token = ? AND (validuntil = 0 OR validuntil > ?) LIMIT 1"
        );
        $st->execute([$token, time()]);
        if ($st->fetchColumn() !== false) {
            $isAuthorized = true;
        }
    }

    if (!$isAuthorized) {
        http_response_code(401);
        echo json_encode(['error' => 'Token atau API Key tidak valid']);
        exit;
    }

    // Optimasi 800 siswa: Gunakan RAM micro-cache (/dev/shm) berdurasi 3 detik
    // agar banyak pengawas yang membuka dashboard bersamaan tidak membebani MySQL dengan JOIN 1.200+ baris.
    $cacheFile = '/dev/shm/dosman_app_users_cache.json';
    if (is_readable($cacheFile) && (time() - @filemtime($cacheFile)) < 3) {
        $cachedJson = @file_get_contents($cacheFile);
        if ($cachedJson !== false && $cachedJson !== '') {
            echo $cachedJson;
            exit;
        }
    }

    // Jalankan stale-check jika diperlukan
    $now = time();
    $staleInc = __DIR__ . '/stale_app_ping_suspend.inc.php';
    if (file_exists($staleInc)) {
        require_once $staleInc;
        if (function_exists('dosman_ujian_suspend_stale_app_ping_users')) {
            dosman_ujian_suspend_stale_app_ping_users($pdo, $prefix, $now);
        }
    }

    // Sinkronkan status kuis aktif (state='inprogress') langsung dari Moodle
    // agar dashboard langsung tahu saat siswa sudah submit & tetap melacak siswa yg keluar saat kuis aktif.
    $activeQuizMap = [];
    $stmtAct = $pdo->query(
        "SELECT qa.userid, qa.quiz, q.name AS quizname, qa.timestart, q.timeclose, q.timelimit
           FROM {$prefix}quiz_attempts qa
           JOIN {$prefix}quiz q ON q.id = qa.quiz
          WHERE qa.state = 'inprogress'
            AND qa.preview = 0
            AND qa.timestart >= UNIX_TIMESTAMP() - 10800
            AND (q.timeclose = 0 OR q.timeclose >= UNIX_TIMESTAMP() - 300)
          ORDER BY qa.timestart ASC"
    );
    foreach ($stmtAct->fetchAll(PDO::FETCH_OBJ) as $aq) {
        $tStart = (int)$aq->timestart;
        $tLimit = (int)$aq->timelimit;
        if ($tLimit > 0 && ($tStart + $tLimit) < ($now - 300)) {
            continue;
        }
        $activeQuizMap[(int)$aq->userid] = [
            'quizid'   => (int)$aq->quiz,
            'quizname' => (string)$aq->quizname,
        ];
    }

    // Ambil setting minimum build, mode akses jaringan, & verifikasi aplikasi dari plugin config
    $strictAppGuard    = dosman_get_strict_app_guard_mode($pdo, $prefix);
    $hasSigCol         = dosman_pdo_has_column($pdo, "{$prefix}local_dosman_ujian_appstatus", 'sig_verified');
    $minAndroidBuild   = 0;
    $minIosBuild       = 0;
    $networkAccessMode = 'both';
    $allowedLocalCidrs = dosman_default_local_cidrs();
    $stmtCfg = $pdo->prepare(
        "SELECT name, value FROM {$prefix}config_plugins
          WHERE plugin = 'local_dosman_ujian'
            AND name IN ('min_android_build', 'min_ios_build', 'network_access_mode', 'allowed_local_cidrs')"
    );
    $stmtCfg->execute();
    while ($cfgRow = $stmtCfg->fetch(PDO::FETCH_ASSOC)) {
        if ($cfgRow['name'] === 'min_android_build') {
            $minAndroidBuild = max(0, (int)$cfgRow['value']);
        } else if ($cfgRow['name'] === 'min_ios_build') {
            $minIosBuild = max(0, (int)$cfgRow['value']);
        } else if ($cfgRow['name'] === 'network_access_mode') {
            $modeVal = trim((string)$cfgRow['value']);
            if ($modeVal === 'local_only' || $modeVal === 'both') {
                $networkAccessMode = $modeVal;
            }
        } else if ($cfgRow['name'] === 'allowed_local_cidrs') {
            $cidrVal = trim((string)$cfgRow['value']);
            if ($cidrVal !== '') {
                $allowedLocalCidrs = $cidrVal;
            }
        }
    }

    // Ambil device terbaru per userid (model, platform, app_version, app_build) dalam 1 query ringan
    $latestDeviceMap = [];
    $stmtDev = $pdo->query(
        "SELECT userid, platform, model, app_version, app_build
           FROM {$prefix}local_dosman_ujian_devices
          ORDER BY last_seen ASC, id ASC"
    );
    foreach ($stmtDev->fetchAll(PDO::FETCH_OBJ) as $d) {
        $latestDeviceMap[(int)$d->userid] = [
            'platform'    => strtolower(trim((string)($d->platform ?? ''))),
            'model'       => trim((string)($d->model ?? '')),
            'app_version' => trim((string)($d->app_version ?? '')),
            'app_build'   => (int)($d->app_build ?? 0),
        ];
    }

    // Query data siswa Moodle & status aplikasi CBT
    // Siswa yang sedang online/ujian berada di paling atas, disusul seluruh siswa Moodle.
    $sql = "SELECT u.id AS userid,
                   u.firstname,
                   u.lastname,
                   u.username,
                   u.email,
                   u.idnumber,
                   u.department,
                   IFNULL(a.lastping, 0) AS lastping,
                   IFNULL(a.ipaddress, '') AS ipaddress,
                   IFNULL(a.lock_status, -1) AS lock_status,
                   IFNULL(a.current_quizid, 0) AS current_quizid,
                   IFNULL(a.platform, '') AS raw_platform,
                   IFNULL(a.app_version, '') AS app_version,
                   IFNULL(a.app_build, 0) AS app_build,
                   " . ($hasSigCol ? "IFNULL(a.sig_verified, 0)" : "0") . " AS sig_verified,
                   IFNULL(q.name, '') AS quiz_name,
                   CASE 
                     WHEN (a.lastping IS NOT NULL AND a.lastping > UNIX_TIMESTAMP() - 300 AND a.lock_status IN (1, 2, 3)) THEN
                       CASE 
                         WHEN a.platform = 'ios' THEN 'ios'
                         WHEN a.platform = 'android' THEN 'android'
                         ELSE 'cbt_app'
                       END
                     ELSE 'none'
                   END AS client_type,
                   GROUP_CONCAT(DISTINCT c.name SEPARATOR ', ') AS cohort_names,
                   CASE
                     WHEN (a.lastping IS NOT NULL AND a.lastping > UNIX_TIMESTAMP() - 300 AND a.lock_status IN (1, 2, 3)) THEN 1
                     ELSE 0
                   END AS is_online
              FROM {$prefix}user u
              LEFT JOIN {$prefix}local_dosman_ujian_appstatus a ON a.userid = u.id
              LEFT JOIN {$prefix}quiz q ON q.id = a.current_quizid AND a.current_quizid > 0
              LEFT JOIN {$prefix}cohort_members cm ON cm.userid = u.id
              LEFT JOIN {$prefix}cohort c ON c.id = cm.cohortid
             WHERE u.deleted = 0 
               AND u.suspended = 0
               AND (a.id IS NOT NULL OR c.name LIKE 'Kelas%' OR u.id = 580 OR u.id IN (2002, 2003, 2004, 2005))
             GROUP BY u.id
             ORDER BY is_online DESC, a.lock_status DESC, a.lastping DESC, u.firstname ASC";

    $rows  = $pdo->query($sql)->fetchAll(PDO::FETCH_OBJ);
    $users = [];
    foreach ($rows as $r) {
        $fname  = trim((string)($r->firstname ?? ''));
        $lname  = trim((string)($r->lastname ?? ''));
        $cnames = trim((string)($r->cohort_names ?? ''));

        // 1. Ekstraksi Nomor Absen & Nama Bersih Siswa
        // Contoh firstname: "08 I Putu Darma Putra" -> no_absen: "08", student_name: "I Putu Darma Putra"
        $noAbsen = '';
        $cleanName = $fname;
        if (preg_match('/^(\d{1,2})\s+(.+)$/', $fname, $m)) {
            $noAbsen = str_pad($m[1], 2, '0', STR_PAD_LEFT);
            $cleanName = trim($m[2]);
        }
        // Bersihkan jika nama masih ada separator pipe (|)
        if (preg_match('/^([^|]+?)\s*\|/i', $cleanName, $m)) {
            $cleanName = trim($m[1]);
        }

        // 2. Ekstraksi Rombel / Kelas & Tahun Penerimaan (Angkatan)
        // Contoh format Moodle: "| XI A | 2024" atau "| X 1 | 2025"
        $full = $fname . ' ' . $lname;
        $className = '';
        $tahunMasuk = '';
        if (preg_match('/\|\s*([^|]+?)\s*\|\s*(\d{4})/i', $full, $m)) {
            $className = trim($m[1]);
            $tahunMasuk = trim($m[2]);
        } else if (preg_match('/\|\s*([^|]+)/i', $full, $m)) {
            $className = trim($m[1]);
        }

        // Fallback nama kelas dari cohort jika belum didapat dari pipe
        if (empty($className)) {
            foreach (explode(',', $cnames) as $cn) {
                $cn = trim($cn);
                if (preg_match('/^(X|XI|XII)\s+[A-Za-z0-9]+/i', $cn)) {
                    $className = $cn;
                    break;
                }
            }
        }
        if (empty($className) && (stripos($cnames, 'Guru') !== false || stripos($lname, 'Guru') !== false)) {
            $className = 'Guru';
        }

        // 3. Ekstraksi Tingkat / Grade Moodle yang akurat
        $grade = '';
        if (preg_match('/\bKelas XII\b/i', $cnames) || preg_match('/\|\s*XII\b/i', $lname) || $tahunMasuk === '2023') {
            $grade = 'Kelas XII';
        } else if (preg_match('/\bKelas XI\b/i', $cnames) || preg_match('/\|\s*XI\b/i', $lname) || $tahunMasuk === '2024') {
            $grade = 'Kelas XI';
        } else if (preg_match('/\bKelas X\b/i', $cnames) || preg_match('/\|\s*X\b/i', $lname) || $tahunMasuk === '2025') {
            $grade = 'Kelas X';
        } else if (stripos($cnames, 'Guru') !== false || stripos($lname, 'Guru') !== false || stripos($lname, 'TIM IT') !== false) {
            $grade = 'Guru / Staf';
        } else {
            $grade = 'Lainnya';
        }

        $uid          = (int)$r->userid;
        $lastPing     = (int)$r->lastping;
        $pingAgeSec   = ($lastPing > 0) ? max(0, $now - $lastPing) : -1;
        $lockStatus   = (int)$r->lock_status;
        $isOnline     = (int)$r->is_online;
        $liveQuizId   = $activeQuizMap[$uid]['quizid'] ?? 0;
        $liveQuizName = $activeQuizMap[$uid]['quizname'] ?? '';
        $sigVerified  = (int)($r->sig_verified ?? 0);

        $isUnresponsive = 0;
        if ($lockStatus !== 2 && $lockStatus !== 3) {
            if ($liveQuizId > 0 && ($pingAgeSec < 0 || $pingAgeSec >= 95)) {
                $isUnresponsive = 1;
            } else if ($isOnline === 1 && $pingAgeSec >= 95) {
                $isUnresponsive = 1;
            }
        }
        $isNoOfficialApp = ($liveQuizId > 0 && $lastPing <= 0) ? 1 : 0;
        $isUnverifiedClient = ($liveQuizId > 0 && ($lastPing <= 0 || ($strictAppGuard !== 'off' && $sigVerified === 0))) ? 1 : 0;

        $clientType = (string)$r->client_type;
        if ($clientType === 'none' && $isUnresponsive === 1) {
            $rawPlat = strtolower(trim((string)($r->raw_platform ?? '')));
            if ($rawPlat === 'ios' || $rawPlat === 'android') {
                $clientType = $rawPlat;
            } else if ($rawPlat !== '') {
                $clientType = 'cbt_app';
            }
        }

        $devInfo       = $latestDeviceMap[$uid] ?? null;
        $rawPlatStr    = strtolower(trim((string)($r->raw_platform ?? '')));
        $devicePlat    = ($rawPlatStr === 'ios' || $rawPlatStr === 'android') ? $rawPlatStr : ($devInfo['platform'] ?? '');
        $rowAppVer     = trim((string)($r->app_version ?? ''));
        $rowAppBuild   = (int)($r->app_build ?? 0);
        $finalAppVer   = ($rowAppVer !== '') ? $rowAppVer : ($devInfo['app_version'] ?? '');
        $finalAppBuild = ($rowAppBuild > 0) ? $rowAppBuild : (int)($devInfo['app_build'] ?? 0);
        $deviceModel   = $devInfo['model'] ?? '';
        $ipAddr        = trim((string)($r->ipaddress ?? ''));
        $networkType   = $ipAddr !== ''
            ? (dosman_is_local_school_ip($ipAddr, $allowedLocalCidrs) ? 'local' : 'online')
            : '';

        $users[] = [
            'userid'          => $uid,
            'firstname'       => $r->firstname ?? '',
            'lastname'        => $r->lastname ?? '',
            'student_name'    => $cleanName,
            'no_absen'        => $noAbsen,
            'class_name'      => $className,
            'tahun_masuk'     => $tahunMasuk,
            'username'        => $r->username ?? '',
            'email'           => $r->email ?? '',
            'idnumber'        => $r->idnumber ?? '',
            'department'      => $r->department ?? '',
            'grade'           => $grade,
            'cohort_names'    => $cnames,
            'lock_status'     => $lockStatus,
            'lastping'        => $lastPing,
            'ping_age_sec'    => $pingAgeSec,
            'is_online'       => $isOnline,
            'is_unresponsive' => $isUnresponsive,
            'ipaddress'       => $ipAddr,
            'network_type'    => $networkType,
            'current_quizid'  => $liveQuizId,
            'quiz_name'       => $liveQuizName,
            'client_type'     => $clientType,
            'device_platform' => $devicePlat,
            'device_model'         => $deviceModel,
            'app_version'          => $finalAppVer,
            'app_build'            => $finalAppBuild,
            'sig_verified'         => $sigVerified,
            'is_no_official_app'   => $isNoOfficialApp,
            'is_unverified_client' => $isUnverifiedClient,
        ];
    }

    // Prioritaskan siswa tanpa aplikasi resmi / tidak merespons saat kuis aktif di bagian teratas daftar Live
    usort($users, static function (array $a, array $b): int {
        $aAnomaly = ($a['is_no_official_app'] === 1 || $a['is_unverified_client'] === 1) ? 1 : 0;
        $bAnomaly = ($b['is_no_official_app'] === 1 || $b['is_unverified_client'] === 1) ? 1 : 0;
        if ($aAnomaly !== $bAnomaly) return $bAnomaly <=> $aAnomaly;
        $aUnrespQuiz = ($a['is_unresponsive'] === 1 && $a['current_quizid'] > 0) ? 1 : 0;
        $bUnrespQuiz = ($b['is_unresponsive'] === 1 && $b['current_quizid'] > 0) ? 1 : 0;
        if ($aUnrespQuiz !== $bUnrespQuiz) return $bUnrespQuiz <=> $aUnrespQuiz;
        if ($a['is_online'] !== $b['is_online']) return $b['is_online'] <=> $a['is_online'];
        if ($a['lock_status'] !== $b['lock_status']) return $b['lock_status'] <=> $a['lock_status'];
        if ($a['lastping'] !== $b['lastping']) return $b['lastping'] <=> $a['lastping'];
        return strcmp((string)$a['firstname'], (string)$b['firstname']);
    });

    $jsonOut = json_encode([
        'server_time'   => $now,
        'plugin_config' => [
            'min_android_build'   => $minAndroidBuild,
            'min_ios_build'       => $minIosBuild,
            'network_access_mode' => $networkAccessMode,
            'strict_app_guard'    => $strictAppGuard,
        ],
        'users'         => $users,
    ]);
    if (is_dir('/dev/shm') && is_writable('/dev/shm')) {
        @file_put_contents($cacheFile, $jsonOut, LOCK_EX);
    }
    echo $jsonOut;

} catch (Throwable $e) {
    http_response_code(500);
    echo json_encode(['error' => 'Server error: ' . $e->getMessage()]);
}
