<?php
/**
 * Dashboard monitoring status aplikasi siswa — Dosman Exam
 *
 * @package    local_dosman_ujian
 * @license    http://www.gnu.org/copyleft/gpl.html GNU GPL v3 or later
 */

require_once('../../config.php');
require_once(__DIR__ . '/exit_schedule_helper.inc.php');
require_login();
require_capability('moodle/site:config', context_system::instance());

$PAGE->set_url(new moodle_url('/local/dosman_ujian/index.php'));
$PAGE->set_context(context_system::instance());
$PAGE->set_title('Monitor Siswa — EXAM DOSMAN');
$PAGE->set_heading('Monitor Siswa');

// Pastikan tabel ada — buat langsung jika belum ada (tanpa perlu upgrade wizard)
$dbman = $DB->get_manager();
$table = new xmldb_table('local_dosman_ujian_appstatus');
if (!$dbman->table_exists($table)) {
    $table->add_field('id',        XMLDB_TYPE_INTEGER, '10', null, XMLDB_NOTNULL, XMLDB_SEQUENCE);
    $table->add_field('userid',    XMLDB_TYPE_INTEGER, '10', null, XMLDB_NOTNULL, null);
    $table->add_field('lastping',  XMLDB_TYPE_INTEGER, '10', null, XMLDB_NOTNULL, null);
    $table->add_field('ipaddress', XMLDB_TYPE_CHAR,    '45', null, null,          null, '');
    $table->add_key('primary',        XMLDB_KEY_PRIMARY,     ['id']);
    $table->add_index('idx_userid',   XMLDB_INDEX_UNIQUE,    ['userid']);
    $table->add_index('idx_lastping', XMLDB_INDEX_NOTUNIQUE, ['lastping']);
    $dbman->create_table($table);
}

// Threshold aktif: ping dalam 5 menit terakhir
$threshold = time() - 300;

$sql = "
    SELECT DISTINCT u.id, u.firstname, u.lastname, u.username,
           a.lastping, a.ipaddress
      FROM {user} u
      JOIN {role_assignments} ra ON ra.userid = u.id
      JOIN {role} r ON r.id = ra.roleid
      LEFT JOIN {local_dosman_ujian_appstatus} a ON a.userid = u.id
     WHERE r.archetype = 'student'
       AND u.deleted  = 0
       AND u.suspended = 0
     ORDER BY (CASE WHEN a.lastping IS NULL THEN 1 ELSE 0 END) ASC,
              a.lastping DESC,
              u.lastname ASC,
              u.firstname ASC
";
$students = $DB->get_records_sql($sql);

$total  = count($students);
$aktif  = 0;
$keluar = 0;
$tidak  = 0;
foreach ($students as $s) {
    if (!$s->lastping)                    $tidak++;
    elseif ($s->lastping >= $threshold)   $aktif++;
    else                                  $keluar++;
}

// ── Ambil daftar Kelas (Moodle Cohort) & Jadwal Password Keluar ───────────────
$cohort_records = $DB->get_records_sql("
    SELECT c.id, c.name, c.idnumber, COUNT(cm.id) AS member_count
      FROM {cohort} c
      LEFT JOIN {cohort_members} cm ON cm.cohortid = c.id
     GROUP BY c.id, c.name, c.idnumber
     ORDER BY c.name ASC
");
$all_classes = [];
foreach ($cohort_records as $cr) {
    $all_classes[] = [
        'id'           => (int)$cr->id,
        'name'         => (string)$cr->name,
        'idnumber'     => (string)($cr->idnumber ?? ''),
        'member_count' => (int)($cr->member_count ?? 0),
    ];
}
usort($all_classes, static fn(array $a, array $b): int => strnatcasecmp($a['name'], $b['name']));
$class_name_map = [];
foreach ($all_classes as $cl) {
    $class_name_map[$cl['id']] = $cl['name'];
}

$raw_sched_json = get_config('local_dosman_ujian', 'exit_password_schedules');
$decoded_sched  = is_string($raw_sched_json) && trim($raw_sched_json) !== ''
    ? json_decode($raw_sched_json, true)
    : [];
$exit_schedules = is_array($decoded_sched) ? dosman_normalize_exit_schedules($decoded_sched) : [];

// ── Handle simpan password / jadwal dari form admin ─────────────────────────
$pwd_saved = false;
$pwd_error = '';
$sched_msg = '';
$sched_err = '';
if ($_SERVER['REQUEST_METHOD'] === 'POST') {
    $post_action = optional_param('action', '', PARAM_ALPHA);
    if ($post_action === 'savepwd') {
        require_sesskey();
        $new_exit_pwd    = trim(optional_param('exit_password',    '', PARAM_RAW_TRIMMED));
        $new_unblock_pwd = trim(optional_param('unblock_password', '', PARAM_RAW_TRIMMED));
        if ($new_exit_pwd === '' && $new_unblock_pwd === '') {
            $pwd_error = 'Isi minimal salah satu password sebelum menyimpan.';
        } else {
            if ($new_exit_pwd    !== '') set_config('admin_exit_password',    $new_exit_pwd,    'local_dosman_ujian');
            if ($new_unblock_pwd !== '') set_config('admin_unblock_password', $new_unblock_pwd, 'local_dosman_ujian');
            $pwd_saved = true;
        }
    } elseif ($post_action === 'savesched') {
        require_sesskey();
        $now         = time();
        $edit_id     = preg_replace('/[^a-zA-Z0-9_-]/', '', trim(optional_param('sched_id', '', PARAM_RAW_TRIMMED)));
        $label       = trim(optional_param('sched_label', '', PARAM_RAW_TRIMMED));
        $sched_pwd   = trim(optional_param('sched_password', '', PARAM_RAW_TRIMMED));
        $start_epoch = optional_param('sched_start_epoch', 0, PARAM_INT);
        $end_epoch   = optional_param('sched_end_epoch',   0, PARAM_INT);
        $start_raw   = trim(optional_param('sched_start', '', PARAM_RAW_TRIMMED));
        $end_raw     = trim(optional_param('sched_end',   '', PARAM_RAW_TRIMMED));
        $all_cls_chk = optional_param('sched_all_classes', 0, PARAM_INT);
        $raw_cids    = optional_param_array('sched_cohort_ids', [], PARAM_INT);

        $start_time = $start_epoch > 0 ? $start_epoch : ($start_raw !== '' ? (int)strtotime($start_raw) : 0);
        $end_time   = $end_epoch   > 0 ? $end_epoch   : ($end_raw   !== '' ? (int)strtotime($end_raw)   : 0);

        $cohort_ids = [];
        if (!$all_cls_chk && is_array($raw_cids)) {
            foreach ($raw_cids as $cid) {
                $cid_int = (int)$cid;
                if ($cid_int > 0) {
                    $cohort_ids[$cid_int] = $cid_int;
                }
            }
            ksort($cohort_ids, SORT_NUMERIC);
            $cohort_ids = array_values($cohort_ids);
        }

        if (strlen($sched_pwd) < 4 || strlen($sched_pwd) > 64) {
            $sched_err = 'Password jadwal harus 4–64 karakter.';
        } elseif ($start_time <= 0 || $end_time <= $start_time) {
            $sched_err = 'Tanggal & jam selesai harus lebih besar dari tanggal & jam mulai.';
        } elseif (!$all_cls_chk && empty($cohort_ids)) {
            $sched_err = 'Pilih minimal 1 kelas atau centang "Berlaku untuk Semua Kelas".';
        } else {
            $updated = false;
            foreach ($exit_schedules as &$existing) {
                if ($edit_id !== '' && $existing['id'] === $edit_id) {
                    $existing['label']      = $label;
                    $existing['password']   = $sched_pwd;
                    $existing['cohort_ids'] = $cohort_ids;
                    $existing['start_time'] = $start_time;
                    $existing['end_time']   = $end_time;
                    $existing['enabled']    = true;
                    $existing['updated_at'] = $now;
                    $updated                = true;
                    break;
                }
            }
            unset($existing);

            if (!$updated) {
                $exit_schedules[] = [
                    'id'         => 'sched_' . $now . '_' . bin2hex(random_bytes(3)),
                    'label'      => $label,
                    'password'   => $sched_pwd,
                    'cohort_ids' => $cohort_ids,
                    'start_time' => $start_time,
                    'end_time'   => $end_time,
                    'enabled'    => true,
                    'created_at' => $now,
                    'updated_at' => $now,
                ];
            }

            $exit_schedules = dosman_normalize_exit_schedules($exit_schedules);
            set_config('exit_password_schedules', json_encode($exit_schedules, JSON_UNESCAPED_UNICODE), 'local_dosman_ujian');
            $sched_msg = $updated
                ? 'Jadwal password keluar berhasil diperbarui.'
                : 'Jadwal password keluar baru berhasil ditambahkan.';
        }
    } elseif ($post_action === 'togglesched') {
        require_sesskey();
        $target_id = preg_replace('/[^a-zA-Z0-9_-]/', '', trim(optional_param('sched_id', '', PARAM_RAW_TRIMMED)));
        $found     = false;
        $new_state = true;
        foreach ($exit_schedules as &$existing) {
            if ($target_id !== '' && $existing['id'] === $target_id) {
                $new_state              = !$existing['enabled'];
                $existing['enabled']    = $new_state;
                $existing['updated_at'] = time();
                $found                  = true;
                break;
            }
        }
        unset($existing);
        if ($found) {
            $exit_schedules = dosman_normalize_exit_schedules($exit_schedules);
            set_config('exit_password_schedules', json_encode($exit_schedules, JSON_UNESCAPED_UNICODE), 'local_dosman_ujian');
            $sched_msg = $new_state ? 'Jadwal diaktifkan.' : 'Jadwal dinonaktifkan sementara.';
        } else {
            $sched_err = 'Jadwal tidak ditemukan.';
        }
    } elseif ($post_action === 'deletesched') {
        require_sesskey();
        $target_id      = preg_replace('/[^a-zA-Z0-9_-]/', '', trim(optional_param('sched_id', '', PARAM_RAW_TRIMMED)));
        $before         = count($exit_schedules);
        $exit_schedules = array_values(array_filter(
            $exit_schedules,
            static fn(array $s): bool => $s['id'] !== $target_id
        ));
        if (count($exit_schedules) < $before) {
            set_config('exit_password_schedules', json_encode($exit_schedules, JSON_UNESCAPED_UNICODE), 'local_dosman_ujian');
            $sched_msg = 'Jadwal password keluar berhasil dihapus.';
        } else {
            $sched_err = 'Jadwal tidak ditemukan.';
        }
    } elseif ($post_action === 'clearexpiredsched') {
        require_sesskey();
        $now            = time();
        $before         = count($exit_schedules);
        $exit_schedules = array_values(array_filter(
            $exit_schedules,
            static fn(array $s): bool => (int)$s['end_time'] >= $now
        ));
        $deleted_cnt    = $before - count($exit_schedules);
        set_config('exit_password_schedules', json_encode($exit_schedules, JSON_UNESCAPED_UNICODE), 'local_dosman_ujian');
        $sched_msg = $deleted_cnt > 0
            ? "{$deleted_cnt} jadwal selesai berhasil dibersihkan."
            : 'Tidak ada jadwal selesai untuk dibersihkan.';
    }
}

// ── Baca password saat ini ───────────────────────────────────────────────────
$cur_exit_pwd    = get_config('local_dosman_ujian', 'admin_exit_password')    ?: '';
$cur_unblock_pwd = get_config('local_dosman_ujian', 'admin_unblock_password') ?: '';

$settings_url = (new moodle_url('/admin/settings.php', ['section' => 'local_dosman_ujian']))->out();

echo $OUTPUT->header();
?>
<style>
:root {
  --blue:  #2563eb; --green: #16a34a; --red: #dc2626;
  --gray:  #6b7280; --border: #e5e7eb; --bg: #f9fafb;
}
.dm { max-width: 1000px; margin: 0 auto; padding: 0 16px 48px; font-family: -apple-system,BlinkMacSystemFont,'Segoe UI',sans-serif; }

/* ── Header bar ── */
.dm-header { display:flex; align-items:center; justify-content:space-between; margin-bottom:24px; flex-wrap:wrap; gap:12px; }
.dm-header h1 { font-size:20px; font-weight:700; color:#111827; margin:0; }
.dm-btn { display:inline-flex; align-items:center; gap:6px; padding:8px 16px; border-radius:8px; font-size:13px; font-weight:600; text-decoration:none; border:1px solid var(--border); color:var(--gray); background:#fff; cursor:pointer; }
.dm-btn:hover { background:var(--bg); }
.dm-btn.primary { background:var(--blue); color:#fff; border-color:var(--blue); }
.dm-btn.primary:hover { background:#1d4ed8; }

/* ── Stat cards ── */
.dm-stats { display:grid; grid-template-columns:repeat(4,1fr); gap:14px; margin-bottom:24px; }
@media(max-width:600px){ .dm-stats { grid-template-columns:repeat(2,1fr); } }
.dm-card { background:#fff; border:1px solid var(--border); border-radius:12px; padding:16px 18px; }
.dm-card .num { font-size:30px; font-weight:700; line-height:1.1; }
.dm-card .lbl { font-size:12px; color:var(--gray); margin-top:4px; }
.dm-card.c-blue  .num { color:var(--blue);  }
.dm-card.c-green .num { color:var(--green); }
.dm-card.c-red   .num { color:var(--red);   }
.dm-card.c-gray  .num { color:var(--gray);  }

/* ── Table panel ── */
.dm-panel { background:#fff; border:1px solid var(--border); border-radius:12px; overflow:hidden; }
.dm-panel-top { display:flex; align-items:center; justify-content:space-between; padding:14px 18px; border-bottom:1px solid var(--border); gap:12px; flex-wrap:wrap; }
.dm-panel-top h2 { font-size:14px; font-weight:700; color:#111827; margin:0; }
.dm-search { padding:7px 12px; border:1px solid var(--border); border-radius:8px; font-size:13px; outline:none; width:220px; }
.dm-search:focus { border-color:var(--blue); }
.dm-timer { font-size:12px; color:var(--gray); white-space:nowrap; }

table.dm-tbl { width:100%; border-collapse:collapse; }
table.dm-tbl th { background:var(--bg); font-size:11px; font-weight:600; color:var(--gray); text-transform:uppercase; letter-spacing:.05em; padding:9px 16px; text-align:left; border-bottom:1px solid var(--border); }
table.dm-tbl td { padding:11px 16px; font-size:13px; color:#1f2937; border-bottom:1px solid #f3f4f6; }
table.dm-tbl tr:last-child td { border-bottom:none; }
table.dm-tbl tr:hover td { background:#fafafa; }

.badge { display:inline-flex; align-items:center; gap:5px; padding:3px 9px; border-radius:999px; font-size:11px; font-weight:600; }
.badge.aktif  { background:#dcfce7; color:#15803d; }
.badge.keluar { background:#fee2e2; color:#b91c1c; }
.badge.tidak  { background:#f3f4f6; color:var(--gray); }
.dot { width:6px; height:6px; border-radius:50%; flex-shrink:0; }
.dot.aktif  { background:var(--green); animation:pulse 1.5s infinite; }
.dot.keluar { background:var(--red); }
.dot.tidak  { background:#d1d5db; }
@keyframes pulse { 0%,100%{opacity:1} 50%{opacity:.35} }

.no-data { text-align:center; padding:40px; color:var(--gray); font-size:14px; }

/* ── Password panel ── */
.dm-pwd-panel { background:#fff; border:1px solid var(--border); border-radius:12px; padding:20px 24px; margin-bottom:24px; }
.dm-pwd-panel h2 { font-size:14px; font-weight:700; color:#111827; margin:0 0 16px; display:flex; align-items:center; gap:8px; }
.dm-pwd-grid { display:grid; grid-template-columns:1fr 1fr; gap:16px; }
@media(max-width:600px){ .dm-pwd-grid { grid-template-columns:1fr; } }
.dm-pwd-field label { display:block; font-size:12px; font-weight:600; color:var(--gray); margin-bottom:5px; }
.dm-pwd-field .field-wrap { display:flex; gap:6px; }
.dm-pwd-field input[type=text],
.dm-pwd-field input[type=datetime-local] { flex:1; width:100%; box-sizing:border-box; padding:8px 11px; border:1px solid var(--border); border-radius:8px; font-size:13.5px; font-family:inherit; outline:none; background:#fff; }
.dm-pwd-field input[type=text] { font-family:monospace; }
.dm-pwd-field input[type=text]:focus,
.dm-pwd-field input[type=datetime-local]:focus { border-color:var(--blue); }
.dm-pwd-field .eye-btn { padding:0 10px; border:1px solid var(--border); border-radius:8px; background:#fff; cursor:pointer; font-size:15px; }
.dm-pwd-actions { margin-top:16px; display:flex; align-items:center; gap:10px; flex-wrap:wrap; }
.dm-pwd-actions .dm-btn { padding:9px 18px; }
.dm-btn.sm { padding:5px 10px; font-size:12px; border-radius:6px; }
.dm-btn.danger { color:#b91c1c; border-color:#fecaca; background:#fef2f2; }
.dm-btn.danger:hover { background:#fee2e2; }
.dm-btn.warn { color:#b45309; border-color:#fde68a; background:#fffbeb; }
.dm-btn.warn:hover { background:#fef3c7; }
.dm-msg { font-size:13px; padding:7px 12px; border-radius:7px; }
.dm-msg.ok  { background:#dcfce7; color:#15803d; }
.dm-msg.err { background:#fee2e2; color:#b91c1c; }
.dm-class-picker { margin-top:8px; padding:12px; border:1px solid var(--border); border-radius:8px; background:var(--bg); }
.dm-class-list { display:grid; grid-template-columns:repeat(auto-fill, minmax(175px, 1fr)); gap:6px; max-height:175px; overflow-y:auto; margin-top:8px; }
.dm-class-item { display:flex; align-items:center; gap:6px; padding:5px 8px; background:#fff; border:1px solid var(--border); border-radius:6px; font-size:12.5px; cursor:pointer; }
.dm-class-item:hover { border-color:var(--blue); }
.badge.upcoming { background:#dbeafe; color:#1d4ed8; }
.badge.disabled { background:#fef3c7; color:#b45309; }
.badge.expired  { background:#f3f4f6; color:var(--gray); }
</style>

<div class="dm">

  <!-- Header -->
  <div class="dm-header">
    <h1>📊 Monitor Siswa — EXAM DOSMAN</h1>
    <div style="display:flex;gap:8px;flex-wrap:wrap">
      <a href="<?= $settings_url ?>" class="dm-btn">⚙️ Pengaturan Plugin</a>
      <button class="dm-btn primary" onclick="location.reload()">↺ Refresh</button>
    </div>
  </div>

  <!-- Stat cards -->
  <div class="dm-stats">
    <div class="dm-card c-blue">
      <div class="num"><?= $total ?></div>
      <div class="lbl">Total Siswa</div>
    </div>
    <div class="dm-card c-green">
      <div class="num"><?= $aktif ?></div>
      <div class="lbl">Aktif di Aplikasi</div>
    </div>
    <div class="dm-card c-red">
      <div class="num"><?= $keluar ?></div>
      <div class="lbl">Keluar / Tidak Aktif</div>
    </div>
    <div class="dm-card c-gray">
      <div class="num"><?= $tidak ?></div>
      <div class="lbl">Tidak Pakai Aplikasi</div>
    </div>
  </div>

  <!-- Panel Password Master -->
  <div class="dm-pwd-panel">
    <h2>🔑 Pengaturan Password Master (Proktor)</h2>
    <p style="font-size:12.5px;color:var(--gray);margin:-8px 0 14px;">
      <strong>Password Keluar Master</strong> berlaku kapan saja untuk semua kelas dan langsung mengikuti perubahan terbaru (cocok untuk penanganan 1–2 siswa bermasalah atau darurat).
    </p>
    <form method="post" action="">
      <input type="hidden" name="action"  value="savepwd">
      <input type="hidden" name="sesskey" value="<?= sesskey() ?>">
      <div class="dm-pwd-grid">
        <div class="dm-pwd-field">
          <label>Password Keluar Master (Proktor)</label>
          <div class="field-wrap">
            <input type="text" id="exit_pwd" name="exit_password"
                   placeholder="Kosongkan = tidak diubah"
                   autocomplete="off">
            <button type="button" class="eye-btn" onclick="togglePwd('exit_pwd')">👁</button>
          </div>
          <div style="margin-top:5px;font-size:11px;color:var(--gray)">
            Saat ini: <code><?= $cur_exit_pwd !== '' ? str_repeat('•', max(4, strlen($cur_exit_pwd)-2)).substr($cur_exit_pwd,-2) : '(belum diset)' ?></code>
          </div>
        </div>
        <div class="dm-pwd-field">
          <label>Password Buka Blokir Siswa</label>
          <div class="field-wrap">
            <input type="text" id="unblock_pwd" name="unblock_password"
                   placeholder="Kosongkan = tidak diubah"
                   autocomplete="off">
            <button type="button" class="eye-btn" onclick="togglePwd('unblock_pwd')">👁</button>
          </div>
          <div style="margin-top:5px;font-size:11px;color:var(--gray)">
            Saat ini: <code><?= $cur_unblock_pwd !== '' ? str_repeat('•', max(4, strlen($cur_unblock_pwd)-2)).substr($cur_unblock_pwd,-2) : '(belum diset)' ?></code>
          </div>
        </div>
      </div>
      <div class="dm-pwd-actions">
        <button type="submit" class="dm-btn primary">💾 Simpan Password Master</button>
        <?php if ($pwd_saved): ?>
          <span class="dm-msg ok">✅ Password berhasil disimpan.</span>
        <?php elseif ($pwd_error): ?>
          <span class="dm-msg err">⚠️ <?= htmlspecialchars($pwd_error) ?></span>
        <?php endif; ?>
      </div>
    </form>
  </div>

  <!-- Panel Password Terjadwal per Sesi, Waktu & Kelas -->
  <div class="dm-pwd-panel" id="sched_panel">
    <div style="display:flex;align-items:center;justify-content:space-between;flex-wrap:wrap;gap:8px;margin-bottom:6px;">
      <h2 style="margin:0;">📅 Password Keluar Terjadwal (Per Sesi, Tanggal/Jam &amp; Kelas)</h2>
      <span style="font-size:12px;color:var(--gray);">Jam Server: <b><?= htmlspecialchars(userdate(time(), '%d %b %Y %H:%M')) ?></b></span>
    </div>
    <p style="font-size:12.5px;color:var(--gray);margin:0 0 14px;">
      Buat jadwal password keluar untuk ujian 1 minggu sekaligus berdasarkan sesi, tanggal/jam mulai–selesai, dan <strong>Kelas</strong>. Siswa dapat keluar menggunakan Password Jadwal yang aktif <strong>ATAU</strong> Password Keluar Master di atas.
    </p>

    <?php if ($sched_msg !== ''): ?>
      <div class="dm-msg ok" style="margin-bottom:12px;">✅ <?= htmlspecialchars($sched_msg) ?></div>
    <?php elseif ($sched_err !== ''): ?>
      <div class="dm-msg err" style="margin-bottom:12px;">⚠️ <?= htmlspecialchars($sched_err) ?></div>
    <?php endif; ?>

    <form method="post" action="" id="sched_form" style="margin-bottom:18px;padding-bottom:18px;border-bottom:1px solid var(--border);">
      <input type="hidden" name="action"            value="savesched">
      <input type="hidden" name="sesskey"           value="<?= sesskey() ?>">
      <input type="hidden" name="sched_id"          id="sched_id"          value="">
      <input type="hidden" name="sched_start_epoch" id="sched_start_epoch" value="0">
      <input type="hidden" name="sched_end_epoch"   id="sched_end_epoch"   value="0">

      <div class="dm-pwd-grid">
        <div class="dm-pwd-field">
          <label for="sched_label">Label Sesi / Hari (Opsional)</label>
          <input type="text" id="sched_label" name="sched_label" maxlength="100"
                 placeholder="Mis. Senin Sesi 1 - Bahasa Indonesia" autocomplete="off" style="font-family:inherit;">
        </div>

        <div class="dm-pwd-field">
          <label for="sched_password">Password Jadwal (4–64 karakter)</label>
          <div class="field-wrap">
            <input type="text" id="sched_password" name="sched_password" maxlength="64"
                   placeholder="Mis. 482910 atau SENIN1" required autocomplete="off">
            <button type="button" class="dm-btn" onclick="randomSchedPwd()" title="Acak 6 digit">🎲 Acak</button>
          </div>
        </div>

        <div class="dm-pwd-field">
          <label for="sched_start">Tanggal &amp; Jam Mulai</label>
          <input type="datetime-local" id="sched_start" name="sched_start" required>
        </div>

        <div class="dm-pwd-field">
          <label for="sched_end">Tanggal &amp; Jam Selesai</label>
          <input type="datetime-local" id="sched_end" name="sched_end" required>
        </div>
      </div>

      <div style="margin-top:12px;">
        <label style="display:inline-flex;align-items:center;gap:6px;font-size:13px;font-weight:600;color:#111827;cursor:pointer;">
          <input type="checkbox" id="sched_all_classes" name="sched_all_classes" value="1" checked onchange="toggleAllClasses()">
          Berlaku untuk Semua Kelas (Semua Siswa)
        </label>

        <div id="sched_class_picker" class="dm-class-picker" style="display:none;">
          <div style="display:flex;justify-content:space-between;align-items:center;gap:8px;flex-wrap:wrap;">
            <input type="text" id="sched_class_search" placeholder="Filter nama kelas (mis. XI A, X 1)…"
                   oninput="filterClassList()"
                   style="padding:6px 10px;border:1px solid var(--border);border-radius:6px;font-size:12.5px;width:240px;outline:none;">
            <span id="sched_class_count" style="font-size:12px;color:var(--gray);">0 kelas dipilih</span>
          </div>
          <div class="dm-class-list" id="sched_class_list">
            <?php if (empty($all_classes)): ?>
              <span style="font-size:12px;color:var(--gray);">Belum ada data Kelas (Cohort) di Moodle.</span>
            <?php else: ?>
              <?php foreach ($all_classes as $cl): ?>
                <label class="dm-class-item" data-cname="<?= htmlspecialchars(strtolower($cl['name']), ENT_QUOTES, 'UTF-8') ?>">
                  <input type="checkbox" class="sched-cls-cb" name="sched_cohort_ids[]"
                         value="<?= (int)$cl['id'] ?>" onchange="updateClassCount()">
                  <span style="overflow:hidden;text-overflow:ellipsis;white-space:nowrap;"
                        title="<?= htmlspecialchars($cl['name'], ENT_QUOTES, 'UTF-8') ?>">
                    <?= htmlspecialchars($cl['name']) ?> <small style="color:var(--gray)">(<?= (int)$cl['member_count'] ?>)</small>
                  </span>
                </label>
              <?php endforeach; ?>
            <?php endif; ?>
          </div>
        </div>
      </div>

      <div class="dm-pwd-actions">
        <button type="submit" class="dm-btn primary" id="sched_submit_btn">💾 Tambah Jadwal</button>
        <button type="button" class="dm-btn" id="sched_cancel_btn" style="display:none;" onclick="cancelEditSchedule()">✕ Batal Edit</button>
      </div>
    </form>

    <div style="display:flex;align-items:center;justify-content:space-between;flex-wrap:wrap;gap:8px;margin-bottom:10px;">
      <strong style="font-size:13px;color:#111827;">Daftar Jadwal Terpasang (<?= count($exit_schedules) ?> jadwal)</strong>
      <?php if (!empty($exit_schedules)): ?>
        <form method="post" action="" style="margin:0;">
          <input type="hidden" name="action"  value="clearexpiredsched">
          <input type="hidden" name="sesskey" value="<?= sesskey() ?>">
          <button type="submit" class="dm-btn sm">🧹 Bersihkan Jadwal Selesai</button>
        </form>
      <?php endif; ?>
    </div>

    <?php if (empty($exit_schedules)): ?>
      <div style="text-align:center;padding:24px 12px;color:var(--gray);font-size:13px;background:var(--bg);border-radius:8px;border:1px dashed var(--border);">
        Belum ada password keluar terjadwal. Tambahkan jadwal di atas untuk sesi ujian mingguan.
      </div>
    <?php else: ?>
      <div style="overflow-x:auto;">
        <table class="dm-tbl">
          <thead>
            <tr>
              <th>Status</th>
              <th>Sesi &amp; Rentang Waktu</th>
              <th>Target Kelas</th>
              <th>Password</th>
              <th style="text-align:right;">Tindakan</th>
            </tr>
          </thead>
          <tbody>
          <?php
          $now_tbl = time();
          foreach ($exit_schedules as $sc):
              $st = dosman_compute_schedule_status($sc, $now_tbl);
              $badge_cls = 'expired'; $badge_txt = 'Selesai';
              if ($st === 'active')        { $badge_cls = 'aktif';    $badge_txt = 'Aktif'; }
              elseif ($st === 'upcoming')  { $badge_cls = 'upcoming'; $badge_txt = 'Terjadwal'; }
              elseif ($st === 'disabled')  { $badge_cls = 'disabled'; $badge_txt = 'Nonaktif'; }

              $target_names = [];
              foreach ($sc['cohort_ids'] as $cid) {
                  $target_names[] = $class_name_map[$cid] ?? ('Kelas #' . $cid);
              }
              $cids_csv = implode(',', array_map('intval', $sc['cohort_ids']));
              $pwd_esc  = htmlspecialchars($sc['password'], ENT_QUOTES, 'UTF-8');
          ?>
            <tr>
              <td><span class="badge <?= $badge_cls ?>"><?= $badge_txt ?></span></td>
              <td>
                <strong><?= htmlspecialchars($sc['label'] !== '' ? $sc['label'] : 'Sesi Terjadwal') ?></strong>
                <div style="font-size:11.5px;color:var(--gray);margin-top:2px;">
                  <?= htmlspecialchars(userdate($sc['start_time'], '%d %b %Y %H:%M')) ?> &rarr;
                  <?= htmlspecialchars(userdate($sc['end_time'], '%d %b %Y %H:%M')) ?>
                </div>
              </td>
              <td>
                <?php if (empty($target_names)): ?>
                  <span class="badge upcoming">Semua Kelas</span>
                <?php else: ?>
                  <?php foreach ($target_names as $tn): ?>
                    <span class="badge tidak" style="margin:1px 2px;"><?= htmlspecialchars($tn) ?></span>
                  <?php endforeach; ?>
                <?php endif; ?>
              </td>
              <td>
                <code id="spwd_<?= htmlspecialchars($sc['id'], ENT_QUOTES, 'UTF-8') ?>"
                      data-real="<?= $pwd_esc ?>" data-shown="0">••••••••</code>
                <button type="button" class="dm-btn sm" style="margin-left:4px;"
                        onclick="toggleSchedPwdCell('<?= htmlspecialchars($sc['id'], ENT_QUOTES, 'UTF-8') ?>')">👁</button>
              </td>
              <td style="text-align:right;white-space:nowrap;">
                <button type="button" class="dm-btn sm"
                        data-id="<?= htmlspecialchars($sc['id'], ENT_QUOTES, 'UTF-8') ?>"
                        data-label="<?= htmlspecialchars($sc['label'], ENT_QUOTES, 'UTF-8') ?>"
                        data-password="<?= $pwd_esc ?>"
                        data-start="<?= (int)$sc['start_time'] ?>"
                        data-end="<?= (int)$sc['end_time'] ?>"
                        data-cohorts="<?= htmlspecialchars($cids_csv, ENT_QUOTES, 'UTF-8') ?>"
                        onclick="editSchedule(this)">✏️ Edit</button>
                <form method="post" action="" style="display:inline;">
                  <input type="hidden" name="action"   value="togglesched">
                  <input type="hidden" name="sesskey"  value="<?= sesskey() ?>">
                  <input type="hidden" name="sched_id" value="<?= htmlspecialchars($sc['id'], ENT_QUOTES, 'UTF-8') ?>">
                  <button type="submit" class="dm-btn sm warn"><?= !empty($sc['enabled']) ? '⏸ Nonaktifkan' : '▶ Aktifkan' ?></button>
                </form>
                <form method="post" action="" style="display:inline;" onsubmit="return confirm('Hapus jadwal ini?')">
                  <input type="hidden" name="action"   value="deletesched">
                  <input type="hidden" name="sesskey"  value="<?= sesskey() ?>">
                  <input type="hidden" name="sched_id" value="<?= htmlspecialchars($sc['id'], ENT_QUOTES, 'UTF-8') ?>">
                  <button type="submit" class="dm-btn sm danger">🗑 Hapus</button>
                </form>
              </td>
            </tr>
          <?php endforeach; ?>
          </tbody>
        </table>
      </div>
    <?php endif; ?>
  </div>

  <!-- Table -->
  <div class="dm-panel">
    <div class="dm-panel-top">
      <h2>Daftar Siswa</h2>
      <div style="display:flex;align-items:center;gap:12px;flex-wrap:wrap">
        <input class="dm-search" id="search" type="text"
               placeholder="Cari nama / username…" oninput="filterTable()">
        <span class="dm-timer">Refresh dalam <b id="cd">30</b>s</span>
      </div>
    </div>

    <?php if (empty($students)): ?>
      <div class="no-data">Belum ada data siswa terdaftar.</div>
    <?php else: ?>
    <table class="dm-tbl" id="tbl">
      <thead>
        <tr>
          <th>#</th>
          <th>Nama</th>
          <th>Username</th>
          <th>Status</th>
          <th>Terakhir Aktif</th>
          <th>IP</th>
        </tr>
      </thead>
      <tbody>
      <?php
      $no = 1;
      foreach ($students as $s):
        $name = htmlspecialchars(fullname($s));
        $uname = htmlspecialchars($s->username);
        $ip    = htmlspecialchars($s->ipaddress ?? '—');
        if (!$s->lastping) {
          $cls = 'tidak'; $label = 'Tidak pakai aplikasi'; $ago = '—';
        } elseif ($s->lastping >= $threshold) {
          $cls = 'aktif'; $label = 'Aktif di Aplikasi';
          $diff = time() - $s->lastping;
          $ago  = $diff < 60 ? 'Baru saja' : floor($diff/60).'m lalu';
        } else {
          $cls = 'keluar'; $label = 'Keluar';
          $diff = time() - $s->lastping;
          $ago  = $diff < 3600
                ? floor($diff/60).'m lalu'
                : userdate($s->lastping, get_string('strftimedatetimeshort','langconfig'));
        }
      ?>
        <tr>
          <td style="color:#9ca3af;font-size:12px"><?= $no++ ?></td>
          <td><strong><?= $name ?></strong></td>
          <td style="color:var(--gray)"><?= $uname ?></td>
          <td><span class="badge <?= $cls ?>"><span class="dot <?= $cls ?>"></span><?= $label ?></span></td>
          <td style="color:var(--gray);font-size:12px"><?= $ago ?></td>
          <td style="color:var(--gray);font-size:12px"><?= $ip ?></td>
        </tr>
      <?php endforeach; ?>
      </tbody>
    </table>
    <?php endif; ?>
  </div>

</div>

<script>
let s = 30;
let pauseAutoReload = false;
const cd = document.getElementById('cd');
setInterval(() => {
  const activeEl = document.activeElement;
  const editingForm = pauseAutoReload || (activeEl && activeEl.closest && activeEl.closest('.dm-pwd-panel'));
  if (editingForm) {
    if (cd) cd.textContent = 'dijeda';
    return;
  }
  s--;
  if (cd) cd.textContent = s;
  if (s <= 0) location.reload();
}, 1000);

function filterTable() {
  const q = document.getElementById('search').value.toLowerCase();
  document.querySelectorAll('#tbl tbody tr').forEach(r => {
    r.style.display = r.textContent.toLowerCase().includes(q) ? '' : 'none';
  });
}

function togglePwd(id) {
  const el = document.getElementById(id);
  if (!el) return;
  el.type = el.type === 'password' ? 'text' : 'password';
}

function toDateTimeLocal(epochSec) {
  const d = new Date((epochSec || Math.floor(Date.now() / 1000)) * 1000);
  const pad = n => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}`;
}

function randomSchedPwd() {
  const el = document.getElementById('sched_password');
  if (el) el.value = String(Math.floor(100000 + Math.random() * 900000));
  pauseAutoReload = true;
}

function updateClassCount() {
  const cnt = document.querySelectorAll('.sched-cls-cb:checked').length;
  const el = document.getElementById('sched_class_count');
  if (el) el.textContent = cnt + ' kelas dipilih';
}

function toggleAllClasses() {
  const cb = document.getElementById('sched_all_classes');
  const picker = document.getElementById('sched_class_picker');
  if (cb && picker) picker.style.display = cb.checked ? 'none' : 'block';
  updateClassCount();
}

function filterClassList() {
  const q = (document.getElementById('sched_class_search')?.value || '').toLowerCase().trim();
  document.querySelectorAll('#sched_class_list .dm-class-item').forEach(item => {
    const cname = item.getAttribute('data-cname') || '';
    item.style.display = (!q || cname.includes(q)) ? 'flex' : 'none';
  });
}

function toggleSchedPwdCell(id) {
  const el = document.getElementById('spwd_' + id);
  if (!el) return;
  const shown = el.getAttribute('data-shown') === '1';
  el.textContent = shown ? '••••••••' : (el.getAttribute('data-real') || '');
  el.setAttribute('data-shown', shown ? '0' : '1');
}

function editSchedule(btn) {
  pauseAutoReload = true;
  document.getElementById('sched_id').value = btn.getAttribute('data-id') || '';
  document.getElementById('sched_label').value = btn.getAttribute('data-label') || '';
  document.getElementById('sched_password').value = btn.getAttribute('data-password') || '';
  document.getElementById('sched_start').value = toDateTimeLocal(Number(btn.getAttribute('data-start') || 0));
  document.getElementById('sched_end').value = toDateTimeLocal(Number(btn.getAttribute('data-end') || 0));

  const rawCohorts = (btn.getAttribute('data-cohorts') || '').split(',').map(x => x.trim()).filter(Boolean);
  const allCb = document.getElementById('sched_all_classes');
  const setCohorts = new Set(rawCohorts);
  if (allCb) allCb.checked = rawCohorts.length === 0;
  document.querySelectorAll('.sched-cls-cb').forEach(cb => {
    cb.checked = setCohorts.has(cb.value);
  });
  toggleAllClasses();

  const submitBtn = document.getElementById('sched_submit_btn');
  const cancelBtn = document.getElementById('sched_cancel_btn');
  if (submitBtn) submitBtn.textContent = '💾 Simpan Perubahan';
  if (cancelBtn) cancelBtn.style.display = 'inline-flex';
  document.getElementById('sched_form')?.scrollIntoView({ behavior: 'smooth', block: 'start' });
}

function cancelEditSchedule() {
  pauseAutoReload = false;
  document.getElementById('sched_id').value = '';
  document.getElementById('sched_label').value = '';
  document.getElementById('sched_password').value = '';
  const nowSec = Math.floor(Date.now() / 1000);
  document.getElementById('sched_start').value = toDateTimeLocal(nowSec);
  document.getElementById('sched_end').value = toDateTimeLocal(nowSec + 7200);
  const allCb = document.getElementById('sched_all_classes');
  if (allCb) allCb.checked = true;
  document.querySelectorAll('.sched-cls-cb').forEach(cb => { cb.checked = false; });
  toggleAllClasses();
  const submitBtn = document.getElementById('sched_submit_btn');
  const cancelBtn = document.getElementById('sched_cancel_btn');
  if (submitBtn) submitBtn.textContent = '💾 Tambah Jadwal';
  if (cancelBtn) cancelBtn.style.display = 'none';
}

// Sembunyikan password field by default (type=password) setelah load + inisialisasi form jadwal
window.addEventListener('DOMContentLoaded', () => {
  ['exit_pwd','unblock_pwd'].forEach(id => {
    const el = document.getElementById(id);
    if (el) el.type = 'password';
  });

  const nowSec = Math.floor(Date.now() / 1000);
  const startEl = document.getElementById('sched_start');
  const endEl = document.getElementById('sched_end');
  if (startEl && !startEl.value) startEl.value = toDateTimeLocal(nowSec);
  if (endEl && !endEl.value) endEl.value = toDateTimeLocal(nowSec + 7200);

  const schedForm = document.getElementById('sched_form');
  if (schedForm) {
    schedForm.addEventListener('input', () => { pauseAutoReload = true; });
    schedForm.addEventListener('submit', () => {
      const sVal = startEl?.value || '';
      const eVal = endEl?.value || '';
      const sMs = sVal ? new Date(sVal).getTime() : 0;
      const eMs = eVal ? new Date(eVal).getTime() : 0;
      document.getElementById('sched_start_epoch').value = Number.isFinite(sMs) ? Math.floor(sMs / 1000) : 0;
      document.getElementById('sched_end_epoch').value = Number.isFinite(eMs) ? Math.floor(eMs / 1000) : 0;
    });
  }
});
</script>

<?php echo $OUTPUT->footer(); ?>
