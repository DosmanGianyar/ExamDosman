<?php
/**
 * Endpoint khusus proktor/guru/admin untuk mengelola daftar
 * Password Keluar Terjadwal (berdasarkan tanggal/jam & Cohort Moodle).
 *
 * Ditolak keras (HTTP 403) bila dipanggil memakai token siswa.
 *
 * POST body (JSON):
 *   { "token": "<wstoken>", "action": "list" | "save" | "toggle" | "delete" | "clear_expired", ... }
 *
 * @package    local_dosman_ujian
 * @license    http://www.gnu.org/copyleft/gpl.html GNU GPL v3 or later
 */

header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: no-store, no-cache, must-revalidate');
header('Access-Control-Allow-Origin: *');
header('Access-Control-Allow-Methods: POST, OPTIONS');
header('Access-Control-Allow-Headers: Content-Type');

require_once __DIR__ . '/device_id_helper.inc.php';
require_once __DIR__ . '/exit_schedule_helper.inc.php';

if ($_SERVER['REQUEST_METHOD'] === 'OPTIONS') {
    http_response_code(204);
    exit;
}

if ($_SERVER['REQUEST_METHOD'] !== 'POST') {
    http_response_code(405);
    echo json_encode(['success' => false, 'message' => 'Method not allowed']);
    exit;
}

/**
 * Ambil seluruh cohort Moodle yang terurut alami.
 */
function dosman_fetch_all_cohorts_pdo(PDO $pdo, string $prefix): array {
    $sql = "SELECT c.id, c.name, c.idnumber, COUNT(cm.id) AS member_count
              FROM {$prefix}cohort c
              LEFT JOIN {$prefix}cohort_members cm ON cm.cohortid = c.id
             GROUP BY c.id, c.name, c.idnumber
             ORDER BY c.name ASC";
    $rows = $pdo->query($sql)->fetchAll(PDO::FETCH_ASSOC);

    $cohorts = [];
    foreach ($rows as $r) {
        $cohorts[] = [
            'id'           => (int)$r['id'],
            'name'         => (string)$r['name'],
            'idnumber'     => (string)($r['idnumber'] ?? ''),
            'member_count' => (int)($r['member_count'] ?? 0),
        ];
    }

    usort($cohorts, static function (array $a, array $b): int {
        return strnatcasecmp($a['name'], $b['name']);
    });

    return $cohorts;
}

/**
 * Lengkapi daftar jadwal dengan status terkini & daftar nama cohort.
 */
function dosman_decorate_schedules(array $schedules, array $cohorts, int $now): array {
    $cohortMap = [];
    foreach ($cohorts as $c) {
        $cohortMap[(int)$c['id']] = $c['name'];
    }

    $out = [];
    foreach ($schedules as $s) {
        $cohortNames = [];
        foreach ($s['cohort_ids'] as $cid) {
            $cohortNames[] = $cohortMap[$cid] ?? ('Cohort #' . $cid);
        }
        $s['cohort_names'] = $cohortNames;
        $s['status']       = dosman_compute_schedule_status($s, $now);
        $out[]             = $s;
    }
    return $out;
}

try {
    $configfile = __DIR__ . '/../../config.php';
    if (!is_readable($configfile)) {
        throw new RuntimeException('config.php tidak dapat dibaca');
    }

    $src = file_get_contents($configfile);
    $cfg = [];
    foreach (['dbtype', 'dbhost', 'dbname', 'dbuser', 'dbpass', 'prefix'] as $key) {
        if (preg_match('/\$CFG->' . $key . '\s*=\s*[\'"]([^\'"]*)[\'"]/', $src, $m)) {
            $cfg[$key] = $m[1];
        }
    }
    if (empty($cfg['dbname'])) {
        throw new RuntimeException('DB config tidak terbaca');
    }

    $prefix = $cfg['prefix'] ?? 'mdl_';
    $pdo    = new PDO(
        'mysql:host=' . $cfg['dbhost'] . ';dbname=' . $cfg['dbname'] . ';charset=utf8mb4',
        $cfg['dbuser'],
        $cfg['dbpass'],
        [
            PDO::ATTR_TIMEOUT => 3,
            PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
        ]
    );

    $body   = json_decode(file_get_contents('php://input'), true) ?: [];
    $token  = trim((string)($body['token'] ?? ''));
    $action = strtolower(trim((string)($body['action'] ?? 'list')));

    if ($token === '') {
        http_response_code(401);
        echo json_encode(['success' => false, 'message' => 'Token tidak boleh kosong.']);
        exit;
    }

    $stmtTok = $pdo->prepare(
        "SELECT userid FROM {$prefix}external_tokens
          WHERE token = ?
            AND (validuntil = 0 OR validuntil > UNIX_TIMESTAMP())
          LIMIT 1"
    );
    $stmtTok->execute([$token]);
    $userid = $stmtTok->fetchColumn();
    if ($userid === false) {
        http_response_code(401);
        echo json_encode(['success' => false, 'message' => 'Token tidak valid atau kedaluwarsa.']);
        exit;
    }

    if (!dosman_is_teacher_or_admin_pdo($pdo, $prefix, (int)$userid)) {
        http_response_code(403);
        echo json_encode(['success' => false, 'message' => 'Hanya guru, proktor, atau admin yang dapat mengelola jadwal password keluar.']);
        exit;
    }

    $now       = time();
    $cohorts   = dosman_fetch_all_cohorts_pdo($pdo, $prefix);
    $schedules = dosman_load_exit_schedules_pdo($pdo, $prefix);

    if ($action === 'save') {
        $editId    = preg_replace('/[^a-zA-Z0-9_-]/', '', trim((string)($body['id'] ?? '')));
        $label     = trim((string)($body['label'] ?? ''));
        $password  = trim((string)($body['password'] ?? ''));
        $startTime = (int)($body['start_time'] ?? 0);
        $endTime   = (int)($body['end_time'] ?? 0);
        $enabled   = array_key_exists('enabled', $body) ? (bool)$body['enabled'] : true;

        if (strlen($password) < 4 || strlen($password) > 64) {
            http_response_code(400);
            echo json_encode(['success' => false, 'message' => 'Password jadwal harus 4–64 karakter.']);
            exit;
        }
        if ($startTime <= 0 || $endTime <= $startTime) {
            http_response_code(400);
            echo json_encode(['success' => false, 'message' => 'Waktu selesai harus lebih besar dari waktu mulai.']);
            exit;
        }

        $cohortIds = [];
        if (isset($body['cohort_ids']) && is_array($body['cohort_ids'])) {
            foreach ($body['cohort_ids'] as $cid) {
                $cidInt = (int)$cid;
                if ($cidInt > 0) {
                    $cohortIds[$cidInt] = $cidInt;
                }
            }
        }
        ksort($cohortIds, SORT_NUMERIC);
        $cohortIds = array_values($cohortIds);

        $updatedExisting = false;
        $savedId         = $editId;
        foreach ($schedules as &$existing) {
            if ($editId !== '' && $existing['id'] === $editId) {
                $existing['label']      = $label;
                $existing['password']   = $password;
                $existing['cohort_ids'] = $cohortIds;
                $existing['start_time'] = $startTime;
                $existing['end_time']   = $endTime;
                $existing['enabled']    = $enabled;
                $existing['updated_at'] = $now;
                $updatedExisting        = true;
                break;
            }
        }
        unset($existing);

        if (!$updatedExisting) {
            $savedId     = 'sched_' . $now . '_' . bin2hex(random_bytes(3));
            $schedules[] = [
                'id'         => $savedId,
                'label'      => $label,
                'password'   => $password,
                'cohort_ids' => $cohortIds,
                'start_time' => $startTime,
                'end_time'   => $endTime,
                'enabled'    => $enabled,
                'created_at' => $now,
                'updated_at' => $now,
            ];
        }

        $schedules = dosman_save_exit_schedules_pdo($pdo, $prefix, $schedules);
        echo json_encode([
            'success'     => true,
            'saved_id'    => $savedId,
            'schedules'   => dosman_decorate_schedules($schedules, $cohorts, $now),
            'cohorts'     => $cohorts,
            'server_time' => $now,
            'message'     => $updatedExisting
                ? 'Jadwal password keluar berhasil diperbarui.'
                : 'Jadwal password keluar baru berhasil ditambahkan.',
        ]);
        exit;
    }

    if ($action === 'toggle') {
        $targetId = preg_replace('/[^a-zA-Z0-9_-]/', '', trim((string)($body['id'] ?? '')));
        $found    = false;
        $newState = true;
        foreach ($schedules as &$existing) {
            if ($targetId !== '' && $existing['id'] === $targetId) {
                $newState               = array_key_exists('enabled', $body)
                    ? (bool)$body['enabled']
                    : !$existing['enabled'];
                $existing['enabled']    = $newState;
                $existing['updated_at'] = $now;
                $found                  = true;
                break;
            }
        }
        unset($existing);

        if (!$found) {
            http_response_code(404);
            echo json_encode(['success' => false, 'message' => 'Jadwal tidak ditemukan.']);
            exit;
        }

        $schedules = dosman_save_exit_schedules_pdo($pdo, $prefix, $schedules);
        echo json_encode([
            'success'     => true,
            'schedules'   => dosman_decorate_schedules($schedules, $cohorts, $now),
            'cohorts'     => $cohorts,
            'server_time' => $now,
            'message'     => $newState ? 'Jadwal diaktifkan.' : 'Jadwal dinonaktifkan sementara.',
        ]);
        exit;
    }

    if ($action === 'delete') {
        $targetId = preg_replace('/[^a-zA-Z0-9_-]/', '', trim((string)($body['id'] ?? '')));
        $before   = count($schedules);
        $schedules = array_values(array_filter(
            $schedules,
            static fn(array $s): bool => $s['id'] !== $targetId
        ));

        if (count($schedules) === $before) {
            http_response_code(404);
            echo json_encode(['success' => false, 'message' => 'Jadwal tidak ditemukan.']);
            exit;
        }

        $schedules = dosman_save_exit_schedules_pdo($pdo, $prefix, $schedules);
        echo json_encode([
            'success'     => true,
            'schedules'   => dosman_decorate_schedules($schedules, $cohorts, $now),
            'cohorts'     => $cohorts,
            'server_time' => $now,
            'message'     => 'Jadwal password keluar berhasil dihapus.',
        ]);
        exit;
    }

    if ($action === 'clear_expired') {
        $before    = count($schedules);
        $schedules = array_values(array_filter(
            $schedules,
            static fn(array $s): bool => (int)$s['end_time'] >= $now
        ));
        $deletedCount = $before - count($schedules);
        $schedules    = dosman_save_exit_schedules_pdo($pdo, $prefix, $schedules);

        echo json_encode([
            'success'       => true,
            'deleted_count' => $deletedCount,
            'schedules'     => dosman_decorate_schedules($schedules, $cohorts, $now),
            'cohorts'       => $cohorts,
            'server_time'   => $now,
            'message'       => $deletedCount > 0
                ? "{$deletedCount} jadwal selesai berhasil dibersihkan."
                : 'Tidak ada jadwal selesai untuk dibersihkan.',
        ]);
        exit;
    }

    // Default: list
    echo json_encode([
        'success'     => true,
        'schedules'   => dosman_decorate_schedules($schedules, $cohorts, $now),
        'cohorts'     => $cohorts,
        'server_time' => $now,
    ]);
} catch (Throwable $e) {
    http_response_code(500);
    echo json_encode(['success' => false, 'message' => 'Terjadi kesalahan server.']);
}
