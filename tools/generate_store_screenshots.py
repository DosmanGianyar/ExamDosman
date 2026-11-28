#!/usr/bin/env python3
"""Generate store screenshots (App Store iOS & Google Play Android) for EXAM DOSMAN v2.9.4.

Uses Headless Chrome + local project assets (WorkSans fonts, school logo, Design Course
illustrations, and offline KaTeX) and verifies pixel dimensions with Pillow.
"""

from __future__ import annotations

import shutil
import subprocess
import sys
import tempfile
from dataclasses import dataclass
from pathlib import Path
from typing import List, Tuple
from PIL import Image

REPO_ROOT = Path(__file__).resolve().parent.parent
ASSETS_DIR = REPO_ROOT / "mobile" / "assets"
IOS_OUT_DIR = REPO_ROOT / "screenshots_ios"
ANDROID_OUT_DIR = REPO_ROOT / "screenshots_android"
APP_VERSION_LABEL = "Dosman Exam v2.9.4"

CHROME_CANDIDATES = [
    Path(r"C:\Program Files\Google\Chrome\Application\chrome.exe"),
    Path(r"C:\Program Files (x86)\Google\Chrome\Application\chrome.exe"),
    Path(r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe"),
    Path(r"C:\Program Files\Microsoft\Edge\Application\msedge.exe"),
]


@dataclass(frozen=True)
class DeviceTarget:
    platform: str  # "ios" or "android"
    folder_name: str
    width: int
    height: int
    base_width: int
    is_tablet: bool = False


IOS_TARGETS: List[DeviceTarget] = [
    DeviceTarget("ios", "iphone_6.9_inch_1320x2868", 1320, 2868, 440, False),
    DeviceTarget("ios", "iphone_6.5_inch_1284x2778", 1284, 2778, 428, False),
    DeviceTarget("ios", "iphone_6.3_inch_1179x2556", 1179, 2556, 393, False),
    DeviceTarget("ios", "ipad_pro_13_inch_2048x2732", 2048, 2732, 1024, True),
]

ANDROID_TARGETS: List[DeviceTarget] = [
    DeviceTarget("android", "phone_1080x1920", 1080, 1920, 412, False),
    DeviceTarget("android", "tablet_7_inch_1200x1920", 1200, 1920, 600, True),
    DeviceTarget("android", "tablet_10_inch_1600x2560", 1600, 2560, 800, True),
]


def find_browser() -> Path:
    for candidate in CHROME_CANDIDATES:
        if candidate.exists():
            return candidate
    raise FileNotFoundError("Chrome/Edge browser executable not found.")


def asset_uri(*parts: str) -> str:
    return ASSETS_DIR.joinpath(*parts).resolve().as_uri()


def common_styles(target: DeviceTarget) -> str:
    scale = target.width / target.base_width
    logical_h = target.height / scale
    return f"""
    @font-face {{
      font-family: 'WorkSans';
      src: url('{asset_uri("fonts", "WorkSans-Regular.ttf")}') format('truetype');
      font-weight: 400;
    }}
    @font-face {{
      font-family: 'WorkSans';
      src: url('{asset_uri("fonts", "WorkSans-Medium.ttf")}') format('truetype');
      font-weight: 500;
    }}
    @font-face {{
      font-family: 'WorkSans';
      src: url('{asset_uri("fonts", "WorkSans-SemiBold.ttf")}') format('truetype');
      font-weight: 600;
    }}
    @font-face {{
      font-family: 'WorkSans';
      src: url('{asset_uri("fonts", "WorkSans-Bold.ttf")}') format('truetype');
      font-weight: 700;
    }}

    :root {{
      --surface: #FFFFFF;
      --canvas: #F7F9FC;
      --soft-card: #F8FAFB;
      --chip-bg: #EEF1F3;
      --divider: #EDF0F2;
      --primary: #00A3E0;
      --primary-deep: #0284C7;
      --primary-soft: #E0F4FD;
      --navy: #17262A;
      --darker-text: #17262A;
      --dark-text: #253840;
      --light-text: #4A6572;
      --muted-text: #767676;
      --success: #15803D;
      --success-soft: #ECFDF5;
      --warning: #B45309;
      --warning-soft: #FFFBEB;
      --danger: #DC2626;
      --danger-soft: #FEF2F2;
    }}

    * {{
      box-sizing: border-box;
      margin: 0;
      padding: 0;
      -webkit-font-smoothing: antialiased;
    }}

    html, body {{
      width: {target.width}px;
      height: {target.height}px;
      overflow: hidden;
      background: var(--canvas);
      font-family: 'WorkSans', -apple-system, BlinkMacSystemFont, sans-serif;
      color: var(--dark-text);
    }}

    .viewport {{
      width: {target.base_width}px;
      height: {logical_h:.3f}px;
      transform: scale({scale:.6f});
      transform-origin: top left;
      display: flex;
      flex-direction: column;
      background: var(--canvas);
      position: relative;
      overflow: hidden;
    }}

    .status-bar {{
      height: {34 if target.platform == 'ios' else 30}px;
      padding: 0 20px;
      display: flex;
      align-items: center;
      justify-content: space-between;
      font-size: 13px;
      font-weight: 700;
      color: var(--darker-text);
      flex-shrink: 0;
      z-index: 20;
    }}

    .status-bar.light-bg {{
      background: transparent;
    }}

    .status-bar.white-bg {{
      background: var(--surface);
    }}

    .status-icons {{
      display: flex;
      align-items: center;
      gap: 6px;
    }}

    .home-indicator-wrap {{
      height: {22 if target.platform == 'ios' else 16}px;
      display: flex;
      align-items: center;
      justify-content: center;
      flex-shrink: 0;
      background: inherit;
    }}

    .home-indicator {{
      width: {134 if target.platform == 'ios' else 104}px;
      height: {5 if target.platform == 'ios' else 4}px;
      border-radius: 999px;
      background: rgba(23, 38, 42, 0.24);
    }}

    .tablet-container {{
      width: 100%;
      max-width: {740 if target.base_width >= 800 else 560}px;
      margin: 0 auto;
    }}
    """


def status_bar_html(target: DeviceTarget, *, white_bg: bool = False) -> str:
    cls = "white-bg" if white_bg else "light-bg"
    if target.platform == "ios":
        return f"""
        <div class="status-bar {cls}">
          <span style="letter-spacing:0.2px;">9:41</span>
          <div class="status-icons">
            <svg width="16" height="11" viewBox="0 0 16 11" fill="currentColor">
              <rect x="0" y="7" width="3" height="4" rx="0.8"/>
              <rect x="4.3" y="5" width="3" height="6" rx="0.8"/>
              <rect x="8.6" y="2.5" width="3" height="8.5" rx="0.8"/>
              <rect x="12.9" y="0" width="3" height="11" rx="0.8"/>
            </svg>
            <svg width="15" height="11" viewBox="0 0 15 11" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round">
              <path d="M1.2 3.6C4.8 0.4 10.2 0.4 13.8 3.6"/>
              <path d="M3.6 6.2C5.8 4.1 9.2 4.1 11.4 6.2"/>
              <circle cx="7.5" cy="9.2" r="1.2" fill="currentColor" stroke="none"/>
            </svg>
            <svg width="24" height="12" viewBox="0 0 24 12" fill="none">
              <rect x="0.8" y="1.2" width="19.5" height="9.6" rx="2.6" stroke="currentColor" stroke-opacity="0.45" stroke-width="1.2"/>
              <rect x="2.4" y="2.8" width="16.3" height="6.4" rx="1.4" fill="currentColor"/>
              <path d="M21.5 4.2C22.3 4.5 22.8 5.2 22.8 6C22.8 6.8 22.3 7.5 21.5 7.8V4.2Z" fill="currentColor" fill-opacity="0.5"/>
            </svg>
          </div>
        </div>
        """
    return f"""
    <div class="status-bar {cls}">
      <span style="font-size:12px;">09:41</span>
      <div class="status-icons" style="font-size:11px;font-weight:600;color:#253840;">
        <span>5G</span>
        <svg width="14" height="11" viewBox="0 0 15 11" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round">
          <path d="M1.2 3.6C4.8 0.4 10.2 0.4 13.8 3.6"/>
          <path d="M3.6 6.2C5.8 4.1 9.2 4.1 11.4 6.2"/>
          <circle cx="7.5" cy="9.2" r="1.1" fill="currentColor" stroke="none"/>
        </svg>
        <svg width="12" height="13" viewBox="0 0 12 13" fill="currentColor">
          <rect x="4" y="0.5" width="4" height="1.5" rx="0.5"/>
          <rect x="1.5" y="2" width="9" height="10.5" rx="1.5"/>
        </svg>
      </div>
    </div>
    """


def footer_bar_html(target: DeviceTarget) -> str:
    return f"""
    <div style="background:#FFFFFF;border-top:1px solid var(--divider);padding:8px 16px 2px 16px;">
      <div style="display:flex;align-items:center;justify-content:center;gap:8px;">
        <img src="{asset_uri('logo_sekolah.png')}" style="width:18px;height:18px;border-radius:999px;object-fit:contain;"/>
        <span style="font-size:11px;font-weight:600;color:var(--light-text);">EXAM DOSMAN &bull; SMA Negeri 1 Gianyar</span>
      </div>
      <div class="home-indicator-wrap"><div class="home-indicator"></div></div>
    </div>
    """


def screen_01_login(target: DeviceTarget) -> str:
    username = "appstore.review" if target.platform == "ios" else "siswa.dosman"
    pad_x = 40 if target.is_tablet else 20
    card_w = "520px" if target.is_tablet else "100%"
    return f"""<!DOCTYPE html>
<html><head><meta charset="utf-8"><style>
{common_styles(target)}
.login-bg {{
  flex: 1;
  display: flex;
  flex-direction: column;
  justify-content: center;
  align-items: center;
  padding: 16px {pad_x}px 18px {pad_x}px;
  position: relative;
  background: radial-gradient(circle at 80% 8%, rgba(0,163,224,0.10) 0%, rgba(247,249,252,0) 48%), var(--canvas);
}}
.logo-ring {{
  width: {104 if target.is_tablet else 88}px;
  height: {104 if target.is_tablet else 88}px;
  border-radius: 999px;
  background: #FFFFFF;
  padding: 6px;
  box-shadow: 0 12px 28px rgba(23,38,42,0.10);
  display: flex;
  align-items: center;
  justify-content: center;
  margin-bottom: 14px;
}}
.logo-ring img {{
  width: 100%;
  height: 100%;
  object-fit: contain;
}}
.school-title {{
  font-size: {22 if target.is_tablet else 19}px;
  font-weight: 700;
  color: var(--darker-text);
  letter-spacing: 0.9px;
  text-align: center;
}}
.school-sub {{
  display: flex;
  align-items: center;
  gap: 8px;
  margin-top: 6px;
  font-size: 12px;
  font-weight: 500;
  color: var(--light-text);
}}
.school-sub .line {{
  width: 18px;
  height: 1.5px;
  background: rgba(0,163,224,0.45);
}}
.brand-pill {{
  margin-top: 12px;
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 6px 14px;
  border-radius: 999px;
  background: var(--primary-soft);
  color: var(--primary-deep);
  font-size: 11px;
  font-weight: 700;
  letter-spacing: 0.6px;
}}
.login-card {{
  margin-top: 20px;
  width: {card_w};
  background: var(--surface);
  border-radius: 24px;
  padding: {28 if target.is_tablet else 22}px;
  box-shadow: 0 14px 36px rgba(23,38,42,0.08);
}}
.qr-btn {{
  margin-top: 16px;
  width: 100%;
  border-radius: 16px;
  padding: 13px 16px;
  background: linear-gradient(135deg, #00A3E0 0%, #0284C7 100%);
  color: #FFFFFF;
  display: flex;
  align-items: center;
  gap: 12px;
  box-shadow: 0 8px 20px rgba(0,163,224,0.28);
}}
.qr-icon-box {{
  width: 38px;
  height: 38px;
  border-radius: 11px;
  background: rgba(255,255,255,0.20);
  display: flex;
  align-items: center;
  justify-content: center;
  flex-shrink: 0;
}}
.divider-row {{
  margin: 16px 0 14px 0;
  display: flex;
  align-items: center;
  gap: 10px;
  color: var(--muted-text);
  font-size: 11.5px;
  font-weight: 600;
}}
.divider-row .hr {{
  flex: 1;
  height: 1px;
  background: var(--divider);
}}
.field-label {{
  font-size: 12px;
  font-weight: 600;
  color: var(--dark-text);
  margin-bottom: 6px;
}}
.input-box {{
  height: 44px;
  border-radius: 14px;
  background: var(--soft-card);
  border: 1px solid #E2E8F0;
  padding: 0 14px;
  display: flex;
  align-items: center;
  gap: 10px;
  font-size: 13.5px;
  font-weight: 500;
  color: var(--darker-text);
  margin-bottom: 12px;
}}
.primary-btn {{
  margin-top: 6px;
  height: 46px;
  border-radius: 14px;
  background: var(--primary-deep);
  color: #FFFFFF;
  font-size: 14.5px;
  font-weight: 700;
  display: flex;
  align-items: center;
  justify-content: center;
  box-shadow: 0 8px 18px rgba(2,132,199,0.25);
}}
</style></head>
<body>
<div class="viewport">
  {status_bar_html(target)}
  <div class="login-bg">
    <div class="logo-ring"><img src="{asset_uri('logo_sekolah.png')}"/></div>
    <div class="school-title">SMA NEGERI 1 GIANYAR</div>
    <div class="school-sub"><span class="line"></span><span>Gianyar, Bali</span><span class="line"></span></div>
    <div class="brand-pill">
      <svg width="13" height="13" viewBox="0 0 24 24" fill="currentColor"><path d="M12 1L3 5v6c0 5.55 3.84 10.74 9 12 5.16-1.26 9-6.45 9-12V5l-9-4z"/></svg>
      <span>EXAM DOSMAN</span>
    </div>

    <div class="login-card">
      <div style="display:flex;align-items:center;gap:12px;">
        <div style="width:42px;height:42px;border-radius:13px;background:var(--primary-soft);color:var(--primary-deep);display:flex;align-items:center;justify-content:center;">
          <svg width="21" height="21" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M15 3h4a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2h-4"/><polyline points="10 17 15 12 10 7"/><line x1="15" y1="12" x2="3" y2="12"/></svg>
        </div>
        <div>
          <div style="font-size:17px;font-weight:700;color:var(--darker-text);">Login Siswa</div>
          <div style="font-size:12px;color:var(--light-text);margin-top:2px;">Masuk lewat kartu QR atau akun Moodle</div>
        </div>
      </div>

      <div class="qr-btn">
        <div class="qr-icon-box">
          <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="#FFFFFF" stroke-width="2"><rect x="3" y="3" width="7" height="7" rx="1"/><rect x="14" y="3" width="7" height="7" rx="1"/><rect x="3" y="14" width="7" height="7" rx="1"/><path d="M14 14h3v3h-3zM18 18h3v3h-3zM18 14h3"/></svg>
        </div>
        <div style="flex:1;">
          <div style="font-size:14px;font-weight:700;">Scan Barcode Kartu Ujian</div>
          <div style="font-size:11px;opacity:0.9;margin-top:2px;">Arahkan kamera ke kartu peserta ujian</div>
        </div>
        <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="#FFFFFF" stroke-width="2.4" stroke-linecap="round"><polyline points="9 18 15 12 9 6"/></svg>
      </div>

      <div class="divider-row"><span class="hr"></span><span>atau masuk manual</span><span class="hr"></span></div>

      <div class="field-label">Username</div>
      <div class="input-box">
        <svg width="17" height="17" viewBox="0 0 24 24" fill="none" stroke="#4A6572" stroke-width="2"><path d="M20 21v-2a4 4 0 0 0-4-4H8a4 4 0 0 0-4 4v2"/><circle cx="12" cy="7" r="4"/></svg>
        <span>{username}</span>
      </div>

      <div class="field-label">Password</div>
      <div class="input-box" style="justify-content:space-between;">
        <div style="display:flex;align-items:center;gap:10px;">
          <svg width="17" height="17" viewBox="0 0 24 24" fill="none" stroke="#4A6572" stroke-width="2"><rect x="3" y="11" width="18" height="11" rx="2"/><path d="M7 11V7a5 5 0 0 1 10 0v4"/></svg>
          <span style="letter-spacing:2.5px;">&bull;&bull;&bull;&bull;&bull;&bull;&bull;&bull;&bull;&bull;</span>
        </div>
        <svg width="17" height="17" viewBox="0 0 24 24" fill="none" stroke="#767676" stroke-width="2"><path d="M1 12s4-8 11-8 11 8 11 8-4 8-11 8-11-8-11-8z"/><circle cx="12" cy="12" r="3"/></svg>
      </div>

      <div class="primary-btn">Masuk ke Ujian</div>
    </div>

    <div style="margin-top:16px;font-size:11.5px;font-weight:500;color:var(--muted-text);">{APP_VERSION_LABEL}</div>
  </div>
  <div class="home-indicator-wrap" style="background:var(--canvas);"><div class="home-indicator"></div></div>
</div>
</body></html>"""


def course_card_html(title: str, category: str, badge: str, badge_ok: bool, idx: int, accent: str, *, compact: bool = False) -> str:
    img_num = (idx % 4) + 1
    tints = ["#E0F4FD", "#EEF2FF", "#ECFDF5", "#FFF7ED"]
    tint = tints[idx % 4]
    badge_bg = "#ECFDF5" if badge_ok else "#EEF1F3"
    badge_fg = "#15803D" if badge_ok else "#4A6572"
    pad = "10px 12px" if compact else "13px 14px"
    mb = "9px" if compact else "12px"
    icon_sz = "44px" if compact else "52px"
    img_sz = "36px" if compact else "44px"
    return f"""
    <div style="background:#FFFFFF;border-radius:18px;padding:{pad};box-shadow:0 6px 18px rgba(23,38,42,0.06);display:flex;align-items:center;gap:11px;margin-bottom:{mb};">
      <div style="width:{icon_sz};height:{icon_sz};border-radius:13px;background:{tint};display:flex;align-items:center;justify-content:center;overflow:hidden;flex-shrink:0;">
        <img src="{asset_uri('design_course', f'interFace{img_num}.png')}" style="width:{img_sz};height:{img_sz};object-fit:contain;"/>
      </div>
      <div style="flex:1;min-width:0;">
        <div style="font-size:13.5px;font-weight:700;color:var(--darker-text);line-height:1.25;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;">{title}</div>
        <div style="display:flex;align-items:center;gap:6px;flex-wrap:wrap;margin-top:5px;">
          <span style="padding:3px 8px;border-radius:8px;background:{tint};color:{accent};font-size:10.5px;font-weight:700;">{category}</span>
          <span style="padding:3px 8px;border-radius:8px;background:{badge_bg};color:{badge_fg};font-size:10.5px;font-weight:600;">{badge}</span>
        </div>
      </div>
      <div style="padding:7px 12px;border-radius:11px;background:var(--navy);color:#FFFFFF;font-size:11.5px;font-weight:700;display:flex;align-items:center;gap:4px;flex-shrink:0;">
        <span>Buka</span>
        <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round"><polyline points="9 18 15 12 9 6"/></svg>
      </div>
    </div>
    """


def screen_02_dashboard(target: DeviceTarget) -> str:
    mode_label = "Akses Terpandu Aktif" if target.platform == "ios" else "Semat Layar Aktif"
    compact = (not target.is_tablet) and ((target.height / (target.width / target.base_width)) < 780)
    cards = [
        ("SAS Ekonomi &mdash; Kelas XII", "Penilaian Akhir", "&#10003; Nilai Terkirim &bull; 1x", True, 0, "#0284C7"),
        ("SAS Matematika Tingkat Lanjut", "Penilaian Akhir", "&#9675; 0x Dikerjakan", False, 1, "#4338CA"),
        ("SAS Kimia &mdash; Kelas XII", "Penilaian Akhir", "&#9675; 0x Dikerjakan", False, 2, "#15803D"),
        ("SAS Bahasa Indonesia &mdash; XII", "Penilaian Akhir", "&#10003; Nilai Terkirim &bull; 1x", True, 3, "#B45309"),
        ("Simulasi &amp; Latihan Ujian", "SIMULASI", "&#10003; Nilai Terkirim &bull; 2x", True, 0, "#0284C7"),
    ]
    if target.is_tablet:
        cards.append(("SAS Fisika Terapan &mdash; XII", "Penilaian Akhir", "&#9675; 0x Dikerjakan", False, 1, "#4338CA"))

    if target.is_tablet:
        cards_html = '<div style="display:grid;grid-template-columns:1fr 1fr;gap:14px;">' + "".join(
            f'<div>{course_card_html(*c)}</div>' for c in cards
        ) + "</div>"
    else:
        cards_html = "".join(course_card_html(*c, compact=compact) for c in cards)

    pad_x = 32 if target.is_tablet else 16
    return f"""<!DOCTYPE html>
<html><head><meta charset="utf-8"><style>
{common_styles(target)}
.top-bar {{
  background: var(--surface);
  padding: 10px {pad_x}px 12px {pad_x}px;
  border-bottom: 1px solid var(--divider);
  display: flex;
  align-items: center;
  justify-content: space-between;
}}
</style></head>
<body>
<div class="viewport">
  {status_bar_html(target, white_bg=True)}
  <div class="top-bar">
    <div style="display:flex;align-items:center;gap:10px;">
      <img src="{asset_uri('logo_sekolah.png')}" style="width:32px;height:32px;border-radius:999px;border:1.5px solid #00A3E0;padding:1px;background:#fff;object-fit:contain;"/>
      <div>
        <div style="font-size:14.5px;font-weight:700;color:var(--darker-text);letter-spacing:0.3px;">EXAM DOSMAN</div>
        <div style="font-size:10.5px;font-weight:500;color:var(--light-text);">SMAN 1 Gianyar</div>
      </div>
    </div>
    <div style="padding:7px 12px;border-radius:12px;background:var(--danger-soft);border:1px solid #FECACA;color:var(--danger);font-size:11.5px;font-weight:700;display:flex;align-items:center;gap:5px;">
      <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.3" stroke-linecap="round"><path d="M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4"/><polyline points="16 17 21 12 16 7"/><line x1="21" y1="12" x2="9" y2="12"/></svg>
      <span>Keluar</span>
    </div>
  </div>

  <div style="flex:1;overflow:hidden;padding:14px {pad_x}px;">
    <div style="background:linear-gradient(135deg,#FFFFFF 0%,#F0F9FF 100%);border-radius:20px;padding:16px;box-shadow:0 8px 22px rgba(23,38,42,0.06);display:flex;align-items:center;justify-content:space-between;gap:12px;">
      <div>
        <div style="font-size:11.5px;font-weight:600;color:var(--primary-deep);">Selamat Datang,</div>
        <div style="font-size:17px;font-weight:700;color:var(--darker-text);margin-top:2px;">Ni Putu Ayu Lestari</div>
        <div style="display:flex;align-items:center;gap:6px;flex-wrap:wrap;margin-top:8px;">
          <span style="padding:4px 9px;border-radius:9px;background:var(--chip-bg);color:var(--dark-text);font-size:11px;font-weight:600;">Kelas XII-1</span>
          <span style="padding:4px 9px;border-radius:9px;background:var(--success-soft);color:var(--success);font-size:11px;font-weight:700;">&#10003; {mode_label}</span>
        </div>
      </div>
      <div style="width:58px;height:58px;border-radius:16px;background:var(--primary-soft);display:flex;align-items:center;justify-content:center;flex-shrink:0;">
        <img src="{asset_uri('design_course', 'interFace1.png')}" style="width:46px;height:46px;object-fit:contain;"/>
      </div>
    </div>

    <div style="margin-top:12px;background:var(--primary-soft);border-radius:16px;padding:11px 13px;display:flex;align-items:center;justify-content:space-between;gap:10px;">
      <div style="min-width:0;">
        <div style="font-size:11.5px;font-weight:700;color:var(--primary-deep);">Ujian Tersimpan Menunggu</div>
        <div style="font-size:11.5px;font-weight:500;color:var(--dark-text);margin-top:2px;">SAS Biologi (35/35 soal siap dikirim)</div>
      </div>
      <div style="padding:7px 11px;border-radius:10px;background:var(--primary-deep);color:#fff;font-size:11px;font-weight:700;white-space:nowrap;">Lanjutkan</div>
    </div>

    <div style="margin-top:12px;background:#FFFFFF;border-radius:16px;height:42px;padding:0 14px;display:flex;align-items:center;gap:8px;box-shadow:0 4px 14px rgba(23,38,42,0.05);">
      <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="#767676" stroke-width="2.2"><circle cx="11" cy="11" r="8"/><line x1="21" y1="21" x2="16.65" y2="16.65"/></svg>
      <span style="font-size:12.5px;color:var(--muted-text);font-weight:500;">Cari mata pelajaran ujian...</span>
    </div>

    <div style="margin:14px 0 10px 0;display:flex;align-items:center;justify-content:space-between;">
      <span style="font-size:13.5px;font-weight:700;color:var(--darker-text);">Daftar Mata Pelajaran</span>
      <span style="padding:3px 9px;border-radius:999px;background:var(--primary-soft);color:var(--primary-deep);font-size:11px;font-weight:700;">{len(cards)} Mapel</span>
    </div>

    {cards_html}
  </div>

  {footer_bar_html(target)}
</div>
</body></html>"""


def option_item_html(letter: str, text_html: str, selected: bool = False, *, compact: bool = False) -> str:
    bg = "#E0F4FD" if selected else "#FFFFFF"
    border = "1.6px solid #0284C7" if selected else "1.2px solid #E5E7EB"
    badge_bg = "#0284C7" if selected else "#EEF1F3"
    badge_fg = "#FFFFFF" if selected else "#253840"
    pad = "8px 11px" if compact else "11px 13px"
    mb = "6px" if compact else "9px"
    right_icon = (
        '<div style="width:22px;height:22px;border-radius:999px;background:#15803D;color:#fff;display:flex;align-items:center;justify-content:center;font-size:13px;font-weight:700;flex-shrink:0;">&#10003;</div>'
        if selected
        else '<div style="width:20px;height:20px;border-radius:999px;border:1.6px solid #CBD5E1;flex-shrink:0;"></div>'
    )
    return f"""
    <div style="background:{bg};border:{border};border-radius:14px;padding:{pad};display:flex;align-items:center;gap:10px;margin-bottom:{mb};box-shadow:0 3px 10px rgba(23,38,42,0.03);">
      <div style="width:26px;height:26px;border-radius:8px;background:{badge_bg};color:{badge_fg};font-size:12px;font-weight:700;display:flex;align-items:center;justify-content:center;flex-shrink:0;">{letter}</div>
      <div style="flex:1;font-size:13px;font-weight:{'600' if selected else '500'};color:var(--darker-text);line-height:1.3;">{text_html}</div>
      {right_icon}
    </div>
    """


def quiz_shell_html(
    target: DeviceTarget,
    *,
    quiz_title: str,
    progress_text: str,
    timer_text: str,
    student_strip: str,
    progress_pct: int,
    q_pill: str,
    question_body_html: str,
    options_html: str,
    finish_btn: bool = False,
    extra_head: str = "",
    extra_body_end: str = "",
) -> str:
    pad_x = 32 if target.is_tablet else 14
    right_btn_bg = "#15803D" if finish_btn else "#0284C7"
    right_btn_txt = "&#10003; Selesai" if finish_btn else "Lanjut &rsaquo;"
    return f"""<!DOCTYPE html>
<html><head><meta charset="utf-8">{extra_head}<style>
{common_styles(target)}
.quiz-header {{
  background: var(--surface);
  padding: 9px {pad_x}px 10px {pad_x}px;
  border-bottom: 1px solid var(--divider);
}}
.quiz-bottom {{
  background: var(--surface);
  border-top: 1px solid var(--divider);
  padding: 10px {pad_x}px 4px {pad_x}px;
}}
</style></head>
<body>
<div class="viewport">
  {status_bar_html(target, white_bg=True)}
  <div class="quiz-header">
    <div style="display:flex;align-items:center;justify-content:space-between;gap:8px;">
      <div style="min-width:0;">
        <div style="font-size:14px;font-weight:700;color:var(--darker-text);white-space:nowrap;overflow:hidden;text-overflow:ellipsis;">{quiz_title}</div>
        <div style="font-size:11px;font-weight:500;color:var(--light-text);margin-top:2px;">{progress_text}</div>
      </div>
      <div style="display:flex;align-items:center;gap:7px;flex-shrink:0;">
        <div style="padding:5px 10px;border-radius:10px;background:var(--primary-soft);color:var(--primary-deep);font-size:12.5px;font-weight:700;font-variant-numeric:tabular-nums;">{timer_text}</div>
        <div style="padding:5px 10px;border-radius:10px;background:var(--danger-soft);border:1px solid #FECACA;color:var(--danger);font-size:11px;font-weight:700;">Keluar</div>
      </div>
    </div>
    <div style="margin-top:8px;padding:6px 10px;border-radius:10px;background:var(--soft-card);display:flex;align-items:center;justify-content:space-between;">
      <span style="font-size:11px;font-weight:600;color:var(--dark-text);">{student_strip}</span>
      <span style="font-size:10.5px;font-weight:600;color:var(--success);">&#9679; Tersimpan Lokal</span>
    </div>
    <div style="margin-top:8px;height:4px;border-radius:999px;background:var(--divider);overflow:hidden;">
      <div style="width:{progress_pct}%;height:100%;background:linear-gradient(90deg,#00A3E0,#0284C7);border-radius:999px;"></div>
    </div>
  </div>

  <div style="flex:1;overflow:hidden;padding:14px {pad_x}px;">
    <div class="{'tablet-container' if target.is_tablet else ''}">
      <div style="background:var(--surface);border-radius:20px;padding:16px;box-shadow:0 8px 22px rgba(23,38,42,0.06);margin-bottom:14px;">
        <div style="display:inline-block;padding:4px 11px;border-radius:999px;background:var(--primary-soft);color:var(--primary-deep);font-size:10.5px;font-weight:700;letter-spacing:0.6px;margin-bottom:11px;">{q_pill}</div>
        {question_body_html}
      </div>
      <div style="font-size:11px;font-weight:700;color:var(--light-text);letter-spacing:0.8px;margin-bottom:9px;">PILIHAN JAWABAN</div>
      {options_html}
    </div>
  </div>

  <div class="quiz-bottom">
    <div style="display:grid;grid-template-columns:1fr 1fr 0.85fr 1fr;gap:7px;">
      <div style="height:40px;border-radius:12px;border:1.2px solid var(--divider);background:var(--surface);color:var(--dark-text);font-size:12px;font-weight:700;display:flex;align-items:center;justify-content:center;">&lsaquo; Sebelum</div>
      <div style="height:40px;border-radius:12px;background:var(--warning-soft);border:1.2px solid #FDE68A;color:var(--warning);font-size:12px;font-weight:700;display:flex;align-items:center;justify-content:center;">No. Soal</div>
      <div style="height:40px;border-radius:12px;border:1.2px solid var(--divider);background:var(--surface);color:var(--light-text);font-size:12px;font-weight:600;display:flex;align-items:center;justify-content:center;">Ragu</div>
      <div style="height:40px;border-radius:12px;background:{right_btn_bg};color:#FFFFFF;font-size:12px;font-weight:700;display:flex;align-items:center;justify-content:center;">{right_btn_txt}</div>
    </div>
    <div style="text-align:center;font-size:10.5px;font-weight:500;color:var(--muted-text);margin-top:6px;">EXAM DOSMAN &bull; SMA Negeri 1 Gianyar</div>
    <div class="home-indicator-wrap"><div class="home-indicator"></div></div>
  </div>
  {extra_body_end}
</div>
</body></html>"""


def screen_03_quiz_table(target: DeviceTarget) -> str:
    compact = (not target.is_tablet) and ((target.height / (target.width / target.base_width)) < 780)
    td_pad = "5px 9px" if compact else "7px 10px"
    body = f"""
    <div style="font-size:{'12.5px' if compact else '13.5px'};line-height:1.45;color:var(--darker-text);margin-bottom:8px;">
      Perhatikan data keuangan <b>CV Andalan</b> per 31 Desember berikut:
    </div>
    <table style="width:100%;border-collapse:collapse;font-size:12px;border-radius:12px;overflow:hidden;border:1px solid #DCE4EC;margin-bottom:8px;">
      <thead>
        <tr style="background:#EEF4FA;color:#17262A;">
          <th style="text-align:left;padding:{td_pad};border-bottom:1px solid #DCE4EC;">Keterangan Akun</th>
          <th style="text-align:right;padding:{td_pad};border-bottom:1px solid #DCE4EC;">Jumlah (Rp)</th>
        </tr>
      </thead>
      <tbody>
        <tr><td style="padding:{td_pad};border-bottom:1px solid #EDF0F2;">Modal Awal</td><td style="text-align:right;padding:{td_pad};border-bottom:1px solid #EDF0F2;">125.000.000</td></tr>
        <tr style="background:#FAFBFD;"><td style="padding:{td_pad};border-bottom:1px solid #EDF0F2;">Pendapatan Jasa</td><td style="text-align:right;padding:{td_pad};border-bottom:1px solid #EDF0F2;">48.500.000</td></tr>
        <tr><td style="padding:{td_pad};border-bottom:1px solid #EDF0F2;">Beban Operasional</td><td style="text-align:right;padding:{td_pad};border-bottom:1px solid #EDF0F2;">19.200.000</td></tr>
        <tr style="background:#FAFBFD;"><td style="padding:{td_pad};border-bottom:1px solid #EDF0F2;">Prive Pemilik</td><td style="text-align:right;padding:{td_pad};border-bottom:1px solid #EDF0F2;">5.000.000</td></tr>
        <tr style="background:#E0F4FD;font-weight:700;"><td style="padding:{td_pad};">Modal Akhir</td><td style="text-align:right;padding:{td_pad};">149.300.000</td></tr>
      </tbody>
    </table>
    <div style="font-size:{'12.5px' if compact else '13.5px'};line-height:1.4;color:var(--darker-text);">
      Berdasarkan data di atas, besarnya <b>laba bersih</b> yang diperoleh CV Andalan adalah ....
    </div>
    """
    opts = (
        option_item_html("A", "Rp 24.300.000,00", compact=compact)
        + option_item_html("B", "Rp 29.300.000,00", selected=True, compact=compact)
        + option_item_html("C", "Rp 34.300.000,00", compact=compact)
        + option_item_html("D", "Rp 43.500.000,00", compact=compact)
        + option_item_html("E", "Rp 53.500.000,00", compact=compact)
    )
    return quiz_shell_html(
        target,
        quiz_title="SAS EKONOMI",
        progress_text="Soal 8 dari 35 &bull; 25 terjawab",
        timer_text="58:07",
        student_strip="Ni Putu Ayu Lestari &bull; Kelas XII-1",
        progress_pct=71,
        q_pill="PERTANYAAN NOMOR 8",
        question_body_html=body,
        options_html=opts,
    )


def screen_04_quiz_katex(target: DeviceTarget) -> str:
    katex_css = asset_uri("katex", "katex.min.css")
    katex_js = asset_uri("katex", "katex.min.js")
    head = f'<link rel="stylesheet" href="{katex_css}">'
    body = """
    <div style="font-size:13.5px;line-height:1.5;color:var(--darker-text);margin-bottom:10px;">
      Diketahui nilai integral tentu dan limit fungsi aljabar sebagai berikut:
    </div>
    <div style="background:var(--soft-card);border:1px solid #E2E8F0;border-radius:14px;padding:12px 10px;margin-bottom:10px;text-align:center;">
      <div id="eq1" style="margin-bottom:8px;"></div>
      <div id="eq2"></div>
    </div>
    <div style="font-size:13.5px;line-height:1.5;color:var(--darker-text);">
      Berdasarkan persamaan di atas, maka nilai dari <span id="eq3"></span> adalah ....
    </div>
    <script src="__KATEX_JS__"></script>
    <script>
      katex.render("a = \\\\int_{1}^{3} (3x^2 - 4x + 5)\\\\,dx", document.getElementById("eq1"), {displayMode: true, throwOnError: false});
      katex.render("b = \\\\lim_{x \\\\to 2} \\\\frac{x^2 - 4}{x - 2}", document.getElementById("eq2"), {displayMode: true, throwOnError: false});
      katex.render("a + 2b", document.getElementById("eq3"), {displayMode: false, throwOnError: false});
    </script>
    """.replace("__KATEX_JS__", katex_js)
    opts = (
        option_item_html("A", "20")
        + option_item_html("B", "24")
        + option_item_html("C", "28", selected=True)
        + option_item_html("D", "32")
        + option_item_html("E", "36")
    )
    return quiz_shell_html(
        target,
        quiz_title="SAS MATEMATIKA TINGKAT LANJUT",
        progress_text="Soal 12 dari 30 &bull; 18 terjawab",
        timer_text="47:15",
        student_strip="I Made Mahendra Putra &bull; Kelas XII-2",
        progress_pct=60,
        q_pill="PERTANYAAN NOMOR 12",
        question_body_html=body,
        options_html=opts,
        extra_head=head,
    )


def screen_05_submit_receipt(target: DeviceTarget) -> str:
    modal = """
    <div style="position:absolute;inset:0;background:rgba(23,38,42,0.45);backdrop-filter:blur(5px);display:flex;align-items:center;justify-content:center;padding:24px;z-index:30;">
      <div style="width:100%;max-width:348px;background:#FFFFFF;border-radius:26px;padding:26px 22px 22px 22px;box-shadow:0 24px 54px rgba(23,38,42,0.28);text-align:center;">
        <div style="width:68px;height:68px;border-radius:999px;background:var(--success-soft);color:var(--success);display:flex;align-items:center;justify-content:center;margin:0 auto 14px auto;">
          <svg width="34" height="34" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round"><polyline points="20 6 9 17 4 12"/></svg>
        </div>
        <div style="font-size:18px;font-weight:700;color:var(--darker-text);letter-spacing:0.3px;">BUKTI UJIAN TERKIRIM</div>
        <div style="font-size:12.5px;color:var(--light-text);line-height:1.45;margin-top:6px;">
          Jawaban Anda telah diterima dan terverifikasi resmi oleh server Moodle.
        </div>

        <div style="margin-top:16px;background:var(--soft-card);border:1px solid var(--divider);border-radius:16px;padding:13px 14px;text-align:left;font-size:12.5px;line-height:1.7;">
          <div style="display:flex;justify-content:space-between;"><span style="color:var(--light-text);">Siswa</span><span style="font-weight:700;color:var(--darker-text);">Ni Putu Ayu Lestari</span></div>
          <div style="display:flex;justify-content:space-between;"><span style="color:var(--light-text);">Kelas</span><span style="font-weight:700;color:var(--primary-deep);">XII-1</span></div>
          <div style="display:flex;justify-content:space-between;"><span style="color:var(--light-text);">Ujian</span><span style="font-weight:700;color:var(--darker-text);">SAS EKONOMI</span></div>
          <div style="display:flex;justify-content:space-between;"><span style="color:var(--light-text);">Terjawab</span><span style="font-weight:700;color:var(--success);">35 / 35 soal</span></div>
          <div style="display:flex;justify-content:space-between;"><span style="color:var(--light-text);">Jam Kirim</span><span style="font-weight:600;color:var(--dark-text);">09:41:12 WITA (#31428)</span></div>
        </div>

        <div style="margin-top:11px;font-size:11px;color:var(--muted-text);line-height:1.45;">
          Salinan bukti tersimpan permanen di perangkat selama aplikasi tidak dihapus.
        </div>

        <div style="margin-top:16px;height:44px;border-radius:14px;background:var(--success);color:#FFFFFF;font-size:14px;font-weight:700;display:flex;align-items:center;justify-content:center;box-shadow:0 8px 18px rgba(21,128,61,0.28);">
          Selesai &amp; Kembali
        </div>
      </div>
    </div>
    """
    return quiz_shell_html(
        target,
        quiz_title="SAS EKONOMI",
        progress_text="Soal 35 dari 35 &bull; 35 terjawab",
        timer_text="12:04",
        student_strip="Ni Putu Ayu Lestari &bull; Kelas XII-1",
        progress_pct=100,
        q_pill="PERTANYAAN NOMOR 35",
        question_body_html='<div style="font-size:13.5px;color:var(--darker-text);line-height:1.5;">Tahapan yang dilakukan akuntan sebelum menyusun laporan posisi keuangan periode berikutnya adalah ....</div>',
        options_html=option_item_html("A", "Menyusun jurnal penutup &amp; neraca saldo setelah penutupan", selected=True) + option_item_html("B", "Menghapus seluruh saldo akun nominal secara manual"),
        finish_btn=True,
        extra_body_end=modal,
    )


def feature_graphic_html() -> str:
    return f"""<!DOCTYPE html>
<html><head><meta charset="utf-8"><style>
@font-face {{ font-family: 'WorkSans'; src: url('{asset_uri("fonts", "WorkSans-Medium.ttf")}') format('truetype'); font-weight: 500; }}
@font-face {{ font-family: 'WorkSans'; src: url('{asset_uri("fonts", "WorkSans-SemiBold.ttf")}') format('truetype'); font-weight: 600; }}
@font-face {{ font-family: 'WorkSans'; src: url('{asset_uri("fonts", "WorkSans-Bold.ttf")}') format('truetype'); font-weight: 700; }}
* {{ box-sizing:border-box; margin:0; padding:0; -webkit-font-smoothing:antialiased; }}
html, body {{
  width: 1024px; height: 500px; overflow: hidden;
  font-family: 'WorkSans', sans-serif;
  background: radial-gradient(circle at 82% 20%, rgba(0,163,224,0.26) 0%, rgba(23,38,42,0) 55%), linear-gradient(135deg, #0F1E24 0%, #17262A 55%, #0D354A 100%);
  color: #FFFFFF;
  display: flex; align-items: center; justify-content: space-between;
  padding: 0 56px;
}}
</style></head>
<body>
  <div style="width:495px;padding-right:16px;">
    <div style="display:flex;align-items:center;gap:16px;margin-bottom:20px;">
      <div style="width:74px;height:74px;border-radius:999px;background:#FFFFFF;padding:5px;display:flex;align-items:center;justify-content:center;box-shadow:0 12px 26px rgba(0,0,0,0.35);">
        <img src="{asset_uri('logo_sekolah.png')}" style="width:100%;height:100%;object-fit:contain;"/>
      </div>
      <div>
        <div style="font-size:13px;font-weight:700;letter-spacing:1.4px;color:#38BDF8;">SMA NEGERI 1 GIANYAR, BALI</div>
        <div style="font-size:38px;font-weight:700;letter-spacing:0.6px;line-height:1.1;margin-top:3px;">EXAM DOSMAN</div>
      </div>
    </div>
    <div style="font-size:18.5px;font-weight:600;color:#E2E8F0;line-height:1.42;">
      Aplikasi Ujian Semi-Offline &amp; Pengawasan Cerdas Terintegrasi Moodle
    </div>
    <div style="display:flex;flex-wrap:wrap;gap:10px;margin-top:22px;">
      <span style="padding:8px 14px;border-radius:999px;background:rgba(0,163,224,0.20);border:1px solid rgba(56,189,248,0.45);font-size:13px;font-weight:700;color:#E0F4FD;">Mode Semat Layar</span>
      <span style="padding:8px 14px;border-radius:999px;background:rgba(16,185,129,0.20);border:1px solid rgba(52,211,153,0.45);font-size:13px;font-weight:700;color:#D1FAE5;">Simpan Lokal Permanen</span>
      <span style="padding:8px 14px;border-radius:999px;background:rgba(255,255,255,0.12);border:1px solid rgba(255,255,255,0.25);font-size:13px;font-weight:700;color:#F8FAFC;">Rumus KaTeX Offline</span>
    </div>
    <div style="margin-top:20px;font-size:12.5px;font-weight:500;color:#94A3B8;">{APP_VERSION_LABEL} &bull; Siap Offline &amp; Anti-Kecurangan</div>
  </div>

  <div style="width:330px;background:#F7F9FC;border-radius:26px;padding:18px;color:#17262A;box-shadow:0 24px 50px rgba(0,0,0,0.40);transform:rotate(-2deg);">
    <div style="display:flex;align-items:center;justify-content:space-between;margin-bottom:12px;">
      <span style="font-size:13px;font-weight:700;">SAS EKONOMI XII</span>
      <span style="padding:4px 9px;border-radius:8px;background:#E0F4FD;color:#0284C7;font-size:11.5px;font-weight:700;">58:07</span>
    </div>
    <div style="background:#FFFFFF;border-radius:16px;padding:14px;box-shadow:0 6px 16px rgba(23,38,42,0.06);margin-bottom:10px;">
      <div style="display:inline-block;padding:3px 8px;border-radius:999px;background:#E0F4FD;color:#0284C7;font-size:9.5px;font-weight:700;margin-bottom:8px;">PERTANYAAN NOMOR 8</div>
      <div style="font-size:12px;font-weight:500;line-height:1.45;color:#253840;">
        Besarnya <b>laba bersih</b> yang diperoleh CV Andalan adalah ....
      </div>
    </div>
    <div style="background:#FFFFFF;border:1px solid #E2E8F0;border-radius:12px;padding:9px 11px;font-size:12px;font-weight:600;margin-bottom:7px;">A. Rp 24.300.000,00</div>
    <div style="background:#E0F4FD;border:1.5px solid #0284C7;border-radius:12px;padding:9px 11px;font-size:12px;font-weight:700;color:#0284C7;display:flex;justify-content:space-between;align-items:center;">
      <span>B. Rp 29.300.000,00</span><span>&#10003;</span>
    </div>
  </div>
</body></html>"""


def render_html_to_png(browser: Path, html: str, out_path: Path, width: int, height: int, temp_dir: Path) -> Tuple[int, int]:
    out_path.parent.mkdir(parents=True, exist_ok=True)
    html_file = temp_dir / f"{out_path.parent.name}_{out_path.stem}.html"
    html_file.write_text(html, encoding="utf-8")

    cmd = [
        str(browser),
        "--headless=new",
        "--disable-gpu",
        "--no-sandbox",
        "--hide-scrollbars",
        "--force-device-scale-factor=1",
        "--virtual-time-budget=3000",
        f"--window-size={width},{height}",
        f"--screenshot={out_path}",
        html_file.as_uri(),
    ]
    res = subprocess.run(cmd, capture_output=True, text=True)
    if res.returncode != 0 or not out_path.exists():
        raise RuntimeError(f"Failed rendering {out_path}: {res.stderr}")

    with Image.open(out_path) as img:
        w, h = img.size
        if (w, h) != (width, height):
            cropped = img.crop((0, 0, width, height))
            cropped.save(out_path, format="PNG")
            return cropped.size
        return w, h


def main() -> int:
    browser = find_browser()
    screens = [
        ("01_login_dan_qr_ujian.png", screen_01_login),
        ("02_beranda_mata_pelajaran.png", screen_02_dashboard),
        ("03_ujian_semi_offline_tabel.png", screen_03_quiz_table),
        ("04_ujian_matematika_katex.png", screen_04_quiz_katex),
        ("05_bukti_ujian_terkirim.png", screen_05_submit_receipt),
    ]

    with tempfile.TemporaryDirectory(prefix="dosman_ss_") as tmp:
        temp_dir = Path(tmp)
        total = 0

        for target in IOS_TARGETS + ANDROID_TARGETS:
            base_dir = IOS_OUT_DIR if target.platform == "ios" else ANDROID_OUT_DIR
            folder = base_dir / target.folder_name
            for filename, builder in screens:
                out_path = folder / filename
                w, h = render_html_to_png(browser, builder(target), out_path, target.width, target.height, temp_dir)
                size_kb = out_path.stat().st_size / 1024
                if (w, h) != (target.width, target.height) or size_kb < 20:
                    raise AssertionError(f"Invalid output {out_path}: {w}x{h} ({size_kb:.1f} KB)")
                total += 1
                print(f"[OK] {target.platform.upper():7s} {target.folder_name}/{filename} -> {w}x{h} ({size_kb:.1f} KB)")

        fg_path = ANDROID_OUT_DIR / "feature_graphic_1024x500.png"
        w, h = render_html_to_png(browser, feature_graphic_html(), fg_path, 1024, 500, temp_dir)
        size_kb = fg_path.stat().st_size / 1024
        if (w, h) != (1024, 500) or size_kb < 20:
            raise AssertionError(f"Invalid feature graphic: {w}x{h}")
        total += 1
        print(f"[OK] ANDROID feature_graphic_1024x500.png -> {w}x{h} ({size_kb:.1f} KB)")
        print(f"\nGenerated and verified {total} PNG store assets successfully.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
