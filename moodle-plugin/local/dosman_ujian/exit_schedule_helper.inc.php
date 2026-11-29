<?php
/**
 * Helper untuk pengelolaan dan resolusi Password Keluar Terjadwal
 * berdasarkan rentang tanggal/jam (server time) dan Cohort Moodle.
 *
 * @package    local_dosman_ujian
 * @license    http://www.gnu.org/copyleft/gpl.html GNU GPL v3 or later
 */

/**
 * Normalisasi array daftar jadwal password keluar agar struktur konsisten,
 * aman dari data rusak, dan terurut kronologis.
 *
 * @param array $raw
 * @return array<int, array<string, mixed>>
 */
function dosman_normalize_exit_schedules(array $raw): array {
    $normalized = [];
    $seenIds    = [];

    foreach ($raw as $idx => $item) {
        if (!is_array($item)) {
            continue;
        }

        $password = trim((string)($item['password'] ?? ''));
        $pwLen    = strlen($password);
        if ($pwLen < 4 || $pwLen > 64) {
            continue;
        }

        $startTime = (int)($item['start_time'] ?? 0);
        $endTime   = (int)($item['end_time'] ?? 0);
        if ($startTime <= 0 || $endTime <= $startTime) {
            continue;
        }

        $id = preg_replace('/[^a-zA-Z0-9_-]/', '', (string)($item['id'] ?? ''));
        if ($id === '' || isset($seenIds[$id])) {
            $id = 'sched_' . $startTime . '_' . $idx . '_' . substr(md5($password . $endTime), 0, 6);
        }
        $seenIds[$id] = true;

        $label = trim((string)($item['label'] ?? ''));
        if (function_exists('mb_substr')) {
            $label = mb_substr($label, 0, 100, 'UTF-8');
        } else {
            $label = substr($label, 0, 100);
        }

        $cohortIds = [];
        if (isset($item['cohort_ids']) && is_array($item['cohort_ids'])) {
            foreach ($item['cohort_ids'] as $cid) {
                $cidInt = (int)$cid;
                if ($cidInt > 0) {
                    $cohortIds[$cidInt] = $cidInt;
                }
            }
        }
        ksort($cohortIds, SORT_NUMERIC);
        $cohortIds = array_values($cohortIds);

        $enabled   = array_key_exists('enabled', $item) ? (bool)$item['enabled'] : true;
        $createdAt = (int)($item['created_at'] ?? 0);
        $updatedAt = (int)($item['updated_at'] ?? 0);

        $normalized[] = [
            'id'         => $id,
            'label'      => $label,
            'password'   => $password,
            'cohort_ids' => $cohortIds,
            'start_time' => $startTime,
            'end_time'   => $endTime,
            'enabled'    => $enabled,
            'created_at' => $createdAt,
            'updated_at' => $updatedAt,
        ];
    }

    usort($normalized, static function (array $a, array $b): int {
        if ($a['start_time'] !== $b['start_time']) {
            return $a['start_time'] <=> $b['start_time'];
        }
        if ($a['end_time'] !== $b['end_time']) {
            return $a['end_time'] <=> $b['end_time'];
        }
        return strcmp($a['id'], $b['id']);
    });

    return $normalized;
}

/**
 * Muat daftar jadwal password keluar dari config_plugins.
 */
function dosman_load_exit_schedules_pdo(PDO $pdo, string $prefix): array {
    $stmt = $pdo->prepare(
        "SELECT value FROM {$prefix}config_plugins
          WHERE plugin = 'local_dosman_ujian' AND name = 'exit_password_schedules'
          LIMIT 1"
    );
    $stmt->execute();
    $raw = $stmt->fetchColumn();
    if ($raw === false || trim((string)$raw) === '') {
        return [];
    }

    $decoded = json_decode((string)$raw, true);
    if (!is_array($decoded)) {
        return [];
    }

    return dosman_normalize_exit_schedules($decoded);
}

/**
 * Simpan daftar jadwal password keluar ke config_plugins.
 */
function dosman_save_exit_schedules_pdo(PDO $pdo, string $prefix, array $schedules): array {
    $normalized = dosman_normalize_exit_schedules($schedules);
    $json       = json_encode($normalized, JSON_UNESCAPED_UNICODE);

    $pdo->prepare(
        "INSERT INTO {$prefix}config_plugins (plugin, name, value)
         VALUES ('local_dosman_ujian', 'exit_password_schedules', ?)
         ON DUPLICATE KEY UPDATE value = VALUES(value)"
    )->execute([$json]);

    return $normalized;
}

/**
 * Ambil daftar cohort ID yang diikuti user berdasarkan username Moodle.
 *
 * @return array<int, int>
 */
function dosman_get_user_cohort_ids_pdo(PDO $pdo, string $prefix, string $username): array {
    $clean = strtolower(trim($username));
    if ($clean === '') {
        return [];
    }

    $stmt = $pdo->prepare(
        "SELECT DISTINCT cm.cohortid
           FROM {$prefix}user u
           JOIN {$prefix}cohort_members cm ON cm.userid = u.id
          WHERE LOWER(u.username) = ? AND u.deleted = 0"
    );
    $stmt->execute([$clean]);
    $rows = $stmt->fetchAll(PDO::FETCH_COLUMN);

    $ids = [];
    foreach ($rows as $cid) {
        $cidInt = (int)$cid;
        if ($cidInt > 0) {
            $ids[$cidInt] = $cidInt;
        }
    }
    return array_values($ids);
}

/**
 * Hitung status jadwal terhadap waktu server saat ini.
 */
function dosman_compute_schedule_status(array $schedule, int $now): string {
    if (empty($schedule['enabled'])) {
        return 'disabled';
    }
    $start = (int)($schedule['start_time'] ?? 0);
    $end   = (int)($schedule['end_time'] ?? 0);
    if ($now < $start) {
        return 'upcoming';
    }
    if ($now > $end) {
        return 'expired';
    }
    return 'active';
}

/**
 * Resolusi daftar password keluar yang sah saat ini untuk siswa tertentu.
 * - Master Password selalu berlaku kapan saja dan untuk semua cohort.
 * - Scheduled Password hanya berlaku jika enabled, $now di antara [start_time, end_time],
 *   dan cohort_ids kosong (semua siswa) atau beririsan dengan $userCohortIds.
 * - Jadwal masa depan / kedaluwarsa TIDAK pernah dikembalikan ke client.
 *
 * @return array{
 *   master_password: string,
 *   scheduled_passwords: array<int, string>,
 *   passwords: array<int, string>,
 *   matched_labels: array<int, string>
 * }
 */
function dosman_resolve_active_exit_passwords(
    string $masterPassword,
    array $schedules,
    array $userCohortIds,
    int $now
): array {
    $master = trim($masterPassword);

    $cohortLookup = [];
    foreach ($userCohortIds as $cid) {
        $cidInt = (int)$cid;
        if ($cidInt > 0) {
            $cohortLookup[$cidInt] = true;
        }
    }

    $scheduledPasswords = [];
    $scheduledSeen      = [];
    $matchedLabels      = [];

    foreach ($schedules as $sched) {
        if (!is_array($sched)) {
            continue;
        }
        $enabled = array_key_exists('enabled', $sched) ? (bool)$sched['enabled'] : true;
        if (!$enabled) {
            continue;
        }

        $pwd   = trim((string)($sched['password'] ?? ''));
        $start = (int)($sched['start_time'] ?? 0);
        $end   = (int)($sched['end_time'] ?? 0);
        if ($pwd === '' || $start <= 0 || $end <= $start) {
            continue;
        }
        if ($now < $start || $now > $end) {
            continue;
        }

        $targetCohorts = [];
        if (isset($sched['cohort_ids']) && is_array($sched['cohort_ids'])) {
            foreach ($sched['cohort_ids'] as $tc) {
                $tcInt = (int)$tc;
                if ($tcInt > 0) {
                    $targetCohorts[] = $tcInt;
                }
            }
        }

        if (!empty($targetCohorts)) {
            $matchesCohort = false;
            foreach ($targetCohorts as $tcInt) {
                if (isset($cohortLookup[$tcInt])) {
                    $matchesCohort = true;
                    break;
                }
            }
            if (!$matchesCohort) {
                continue;
            }
        }

        if (!isset($scheduledSeen[$pwd])) {
            $scheduledSeen[$pwd]  = true;
            $scheduledPasswords[] = $pwd;
        }
        $lbl = trim((string)($sched['label'] ?? ''));
        if ($lbl !== '') {
            $matchedLabels[] = $lbl;
        }
    }

    $validPasswords = [];
    $validSeen      = [];
    if ($master !== '') {
        $validSeen[$master] = true;
        $validPasswords[]   = $master;
    }
    foreach ($scheduledPasswords as $sp) {
        if (!isset($validSeen[$sp])) {
            $validSeen[$sp]   = true;
            $validPasswords[] = $sp;
        }
    }

    return [
        'master_password'     => $master,
        'scheduled_passwords' => $scheduledPasswords,
        'passwords'           => $validPasswords,
        'matched_labels'      => $matchedLabels,
    ];
}
