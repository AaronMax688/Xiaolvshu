#!/usr/bin/env python3
"""生成“小绿书”十款 SVG Logo 与本地展示页。

全部图形由纯 SVG 矢量代码手写生成，不调用任何图像生成模型，也不依赖第三方库。
运行方式：python scripts/generate_logos.py
输出目录：logos/svg/*.svg 与 logos/index.html
"""

from __future__ import annotations

import html
import json
import math
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT_DIR = ROOT / "logos"
SVG_DIR = OUT_DIR / "svg"

# 统一色板：森林绿、翡翠绿、薄荷绿、青柠点缀
INK = "#0B3D2E"
DEEP = "#08402F"
FOREST = "#0E5C45"
GREEN = "#14A06D"
EMERALD = "#25C386"
MINT = "#BDEBD3"
MINT_LIGHT = "#E6F8EE"
LIME = "#B9F26B"
WHITE = "#FFFFFF"


# ---------------------------------------------------------------------------
# 基础工具
# ---------------------------------------------------------------------------


def robot(
    cx: float,
    cy: float,
    s: float = 1.0,
    stroke: str = WHITE,
    sw: float = 7.0,
    fill: str = "none",
    ear_fill: str = "none",
    eye_fill: str = LIME,
    eye_stroke: str = "none",
    eye_sw: float = 2.5,
    antenna_fill: str | None = None,
    mouth: str = "line",
    opacity: float = 1.0,
) -> str:
    """简笔机器人头部：天线 + 圆角矩形头 + 双耳 + 圆眼 + 短线嘴。

    本地坐标以头部中心为原点，整体范围约为 x[-64, 64]、y[-71, 42]。
    """
    antenna_fill = antenna_fill or eye_fill
    if mouth == "smile":
        mouth_d = "M -14 22 Q 0 30 14 22"
    elif mouth == "flat":
        mouth_d = "M -16 24 H 16"
    else:
        mouth_d = "M -14 23 H 14"

    parts = [
        f'<g transform="translate({cx} {cy}) scale({s})" opacity="{opacity}" '
        f'fill="none" stroke="{stroke}" stroke-width="{sw}" '
        f'stroke-linecap="round" stroke-linejoin="round">',
        # 双耳先画，让头部轮廓压住耳根
        f'<rect x="-64" y="-14" width="14" height="28" rx="6" fill="{ear_fill}"/>',
        f'<rect x="50" y="-14" width="14" height="28" rx="6" fill="{ear_fill}"/>',
        # 天线
        '<path d="M 0 -42 L 0 -58"/>',
        f'<circle cx="0" cy="-64" r="7.2" fill="{antenna_fill}" stroke="{stroke}" '
        f'stroke-width="{sw * 0.72:.2f}"/>',
        # 头部
        f'<rect x="-50" y="-42" width="100" height="84" rx="24" fill="{fill}"/>',
        # 眼睛
        f'<circle cx="-21" cy="1" r="7.4" fill="{eye_fill}" stroke="{eye_stroke}" '
        f'stroke-width="{eye_sw}"/>',
        f'<circle cx="21" cy="1" r="7.4" fill="{eye_fill}" stroke="{eye_stroke}" '
        f'stroke-width="{eye_sw}"/>',
        # 嘴
        f'<path d="{mouth_d}"/>',
        "</g>",
    ]
    return "".join(parts)


def polar(cx: float, cy: float, r: float, deg: float) -> tuple[float, float]:
    rad = math.radians(deg)
    return cx + r * math.cos(rad), cy + r * math.sin(rad)


def arc_path(cx: float, cy: float, r: float, a0: float, a1: float) -> str:
    x0, y0 = polar(cx, cy, r, a0)
    x1, y1 = polar(cx, cy, r, a1)
    large = 1 if abs(a1 - a0) > 180 else 0
    sweep = 1 if a1 > a0 else 0
    return f"M {x0:.2f} {y0:.2f} A {r} {r} 0 {large} {sweep} {x1:.2f} {y1:.2f}"


def annular_sector(cx: float, cy: float, r_out: float, r_in: float, a0: float, a1: float) -> str:
    """顺时针角度增大的环形扇区，用于“书页环抱”方案。"""
    ox0, oy0 = polar(cx, cy, r_out, a0)
    ox1, oy1 = polar(cx, cy, r_out, a1)
    ix1, iy1 = polar(cx, cy, r_in, a1)
    ix0, iy0 = polar(cx, cy, r_in, a0)
    large = 1 if abs(a1 - a0) > 180 else 0
    return (
        f"M {ox0:.2f} {oy0:.2f} A {r_out} {r_out} 0 {large} 1 {ox1:.2f} {oy1:.2f} "
        f"L {ix1:.2f} {iy1:.2f} A {r_in} {r_in} 0 {large} 0 {ix0:.2f} {iy0:.2f} Z"
    )


def wrap_svg(title: str, desc: str, defs: str, body: str) -> str:
    return (
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512" '
        'width="512" height="512" role="img" aria-labelledby="logo-title logo-desc">\n'
        f'  <title id="logo-title">{html.escape(title)}</title>\n'
        f'  <desc id="logo-desc">{html.escape(desc)}</desc>\n'
        f"  <defs>\n{defs}\n  </defs>\n"
        '  <rect width="512" height="512" fill="#FFFFFF"/>\n'
        f"{body}\n"
        "</svg>\n"
    )


# ---------------------------------------------------------------------------
# 01 立书 · 封面经典
# ---------------------------------------------------------------------------


def logo_01() -> str:
    defs = """
    <linearGradient id="l1-cover" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#2DD190"/>
      <stop offset="0.48" stop-color="#14A571"/>
      <stop offset="1" stop-color="#0A6B50"/>
    </linearGradient>
    <linearGradient id="l1-spine" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0" stop-color="#062F24"/>
      <stop offset="0.55" stop-color="#0E5F49"/>
      <stop offset="1" stop-color="#0A4A39"/>
    </linearGradient>
    <linearGradient id="l1-pages" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#F8FFFA"/>
      <stop offset="1" stop-color="#C6EBD8"/>
    </linearGradient>
    <linearGradient id="l1-shine" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#FFFFFF" stop-opacity="0.32"/>
      <stop offset="0.45" stop-color="#FFFFFF" stop-opacity="0"/>
    </linearGradient>
    <linearGradient id="l1-ribbon" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0" stop-color="#D2FA8E"/>
      <stop offset="0.55" stop-color="#B9F26B"/>
      <stop offset="1" stop-color="#8BD84A"/>
    </linearGradient>
    """
    body = f"""
  <ellipse cx="252" cy="436" rx="146" ry="14" fill="{INK}" opacity="0.10"/>
  <!-- 书芯与外封底：向右下错位，形成克制的厚度 -->
  <rect x="152" y="116" width="226" height="296" rx="28" fill="#0A4737"/>
  <rect x="149" y="113" width="224" height="296" rx="27" fill="url(#l1-pages)"/>
  <g stroke="#84C9AC" stroke-width="2.2" opacity="0.75">
    <path d="M 366 144 V 372"/>
    <path d="M 372 150 V 365"/>
  </g>
  <!-- 书签飘带 -->
  <path d="M 306 372 H 330 V 438 L 318 428 L 306 438 Z" fill="url(#l1-ribbon)"/>
  <path d="M 325 372 H 330 V 438 L 318 428 L 325 419 Z" fill="#5EA636" opacity="0.28"/>
  <!-- 封面与书脊 -->
  <rect x="140" y="104" width="220" height="298" rx="28" fill="url(#l1-cover)"/>
  <rect x="140" y="104" width="220" height="298" rx="28" fill="url(#l1-shine)"/>
  <rect x="108" y="112" width="54" height="286" rx="22" fill="url(#l1-spine)"/>
  <rect x="117" y="128" width="8" height="254" rx="4" fill="#FFFFFF" opacity="0.15"/>
  <rect x="108" y="166" width="54" height="13" rx="6.5" fill="#052A20" opacity="0.58"/>
  <rect x="112" y="180" width="42" height="3" rx="1.5" fill="#FFFFFF" opacity="0.12"/>
  <rect x="108" y="344" width="54" height="13" rx="6.5" fill="#052A20" opacity="0.58"/>
  <rect x="112" y="358" width="42" height="3" rx="1.5" fill="#FFFFFF" opacity="0.12"/>
  <rect x="160" y="124" width="180" height="258" rx="20" fill="none" stroke="#FFFFFF" stroke-width="2" opacity="0.16"/>
  {robot(250, 242, 1.18, stroke="#FFFFFF", sw=6.6, fill="none", eye_fill=LIME, eye_stroke="none", antenna_fill=LIME)}
  <!-- 封面下部的标题暗示与青柠点缀 -->
  <rect x="184" y="344" width="70" height="9" rx="4.5" fill="#FFFFFF" opacity="0.66"/>
  <rect x="184" y="360" width="46" height="9" rx="4.5" fill="#FFFFFF" opacity="0.38"/>
  <circle cx="306" cy="353" r="7" fill="{LIME}"/>
  <circle cx="303.5" cy="350.5" r="2.2" fill="#FFFFFF" opacity="0.55"/>
"""
    return wrap_svg(
        "小绿书 Logo 01 · 立书",
        "白底、绿色立书封面、白色简笔机器人与青柠书签的微 3D 矢量标志。",
        defs,
        body,
    )


# ---------------------------------------------------------------------------
# 02 开卷 · 机器人探头
# ---------------------------------------------------------------------------


def logo_02() -> str:
    defs = """
    <linearGradient id="l2-page-l" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#FFFFFF"/>
      <stop offset="1" stop-color="#D6F0E2"/>
    </linearGradient>
    <linearGradient id="l2-page-r" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#F4FFF9"/>
      <stop offset="1" stop-color="#BFE9D6"/>
    </linearGradient>
    <linearGradient id="l2-cover" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#116A51"/>
      <stop offset="1" stop-color="#07382B"/>
    </linearGradient>
    <linearGradient id="l2-head" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#FFFFFF"/>
      <stop offset="1" stop-color="#EAF9F1"/>
    </linearGradient>
    """
    body = f"""
  <ellipse cx="256" cy="416" rx="172" ry="15" fill="{INK}" opacity="0.10"/>
  <!-- 机器人：头部先画，书页随后遮住颈部，形成“从书中探头”的关系 -->
  <rect x="241" y="196" width="30" height="68" rx="11" fill="#CFF0DE" stroke="#0D5B45" stroke-width="7"/>
  {robot(256, 158, 1.0, stroke="#0D5B45", sw=7.2, fill="url(#l2-head)", ear_fill="#D5F2E2", eye_fill=LIME, eye_stroke="#0D5B45", eye_sw=3.0, antenna_fill=LIME, mouth="line")}
  <!-- 书的底封与三层书芯：逐层上移，制造厚度 -->
  <path d="M 256 270 C 212 244 154 236 94 256 L 80 356 C 148 340 208 356 256 392 Z" fill="url(#l2-cover)"/>
  <path d="M 256 270 C 300 244 358 236 418 256 L 432 356 C 364 340 304 356 256 392 Z" fill="url(#l2-cover)"/>
  <path d="M 256 264 C 212 238 156 230 98 248 L 86 344 C 148 328 208 342 256 378 Z" fill="#7DCBAB"/>
  <path d="M 256 264 C 300 238 356 230 414 248 L 426 344 C 364 328 304 342 256 378 Z" fill="#9DDCC0"/>
  <path d="M 256 258 C 212 232 158 224 102 242 L 90 338 C 150 322 208 336 256 372 Z" fill="#C0E9D6"/>
  <path d="M 256 258 C 300 232 354 224 410 242 L 422 338 C 362 322 304 336 256 372 Z" fill="#D9F3E6"/>
  <!-- 最上层书页 -->
  <path d="M 256 252 C 214 228 158 220 100 238 L 88 338 C 150 324 208 338 256 372 Z" fill="url(#l2-page-l)"/>
  <path d="M 256 252 C 298 228 354 220 412 238 L 424 338 C 362 324 304 338 256 372 Z" fill="url(#l2-page-r)"/>
  <!-- 页顶高光 -->
  <path d="M 250 248 C 210 226 158 218 104 234" fill="none" stroke="#FFFFFF" stroke-width="3" opacity="0.85"/>
  <path d="M 262 248 C 302 226 354 218 408 234" fill="none" stroke="#FFFFFF" stroke-width="3" opacity="0.85"/>
  <!-- 页面内容线 -->
  <g fill="none" stroke="#2E9272" stroke-linecap="round" opacity="0.42">
    <path d="M 138 286 L 208 274" stroke-width="7"/>
    <path d="M 134 304 L 222 290" stroke-width="7"/>
    <path d="M 130 322 L 194 313" stroke-width="7"/>
    <path d="M 374 286 L 304 274" stroke-width="7"/>
    <path d="M 378 304 L 290 290" stroke-width="7"/>
    <path d="M 382 322 L 318 313" stroke-width="7"/>
    <path d="M 334 278 L 360 286" stroke-width="6" stroke="#0F8F64" opacity="0.85"/>
  </g>
  <circle cx="366" cy="258" r="6" fill="{LIME}"/>
  <!-- 书脊中缝与两侧内阴影 -->
  <path d="M 250 254 C 250 294 250 332 250 368" fill="none" stroke="#0B4B39" stroke-width="9" opacity="0.10"/>
  <path d="M 262 254 C 262 294 262 332 262 368" fill="none" stroke="#0B4B39" stroke-width="9" opacity="0.08"/>
  <path d="M 256 254 C 256 294 256 334 256 372" fill="none" stroke="#0B4B39" stroke-width="5.5" stroke-linecap="round"/>
"""
    return wrap_svg(
        "小绿书 Logo 02 · 开卷",
        "白底、绿色摊开书本、从书脊中探头的简笔机器人，带层叠书页的微 3D 矢量标志。",
        defs,
        body,
    )


# ---------------------------------------------------------------------------
# 03 方寸 · 等距书砖
# ---------------------------------------------------------------------------


def logo_03() -> str:
    defs = """
    <linearGradient id="l3-top" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#35D493"/>
      <stop offset="0.55" stop-color="#1BB77C"/>
      <stop offset="1" stop-color="#118A64"/>
    </linearGradient>
    <linearGradient id="l3-left" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#126E55"/>
      <stop offset="1" stop-color="#083B2D"/>
    </linearGradient>
    <linearGradient id="l3-right" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#F5FFF9"/>
      <stop offset="0.55" stop-color="#D4F0E1"/>
      <stop offset="1" stop-color="#A9DFC3"/>
    </linearGradient>
    <linearGradient id="l3-ribbon" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0" stop-color="#D6FB96"/>
      <stop offset="0.6" stop-color="#B9F26B"/>
      <stop offset="1" stop-color="#8CD94C"/>
    </linearGradient>
    <clipPath id="l3-clip-right">
      <path d="M 272 266 L 402 205 L 402 298 L 272 360 Z"/>
    </clipPath>
    """
    body = f"""
  <ellipse cx="256" cy="382" rx="164" ry="24" fill="{INK}" opacity="0.09"/>
  <!-- 右侧书芯 -->
  <path d="M 256 254 L 414 182 L 414 308 L 256 380 Z" fill="url(#l3-right)" stroke="#BFE9D7" stroke-width="12" stroke-linejoin="round"/>
  <g clip-path="url(#l3-clip-right)" fill="none" stroke="#5DB494" stroke-width="3.5" opacity="0.55">
    <path d="M 250 278 L 420 206"/>
    <path d="M 250 300 L 420 228"/>
    <path d="M 250 322 L 420 250"/>
    <path d="M 250 345 L 420 273"/>
    <path d="M 250 368 L 420 296"/>
  </g>
  <path d="M 268 254 L 268 374" fill="none" stroke="#0B4B39" stroke-width="16" opacity="0.12"/>
  <!-- 左侧书脊 -->
  <path d="M 98 182 L 256 254 L 256 380 L 98 308 Z" fill="url(#l3-left)" stroke="#0E6650" stroke-width="12" stroke-linejoin="round"/>
  <!-- 书脊竹节 -->
  <path d="M 119 193 L 140 203 L 140 329 L 119 319 Z" fill="#052F24" opacity="0.55"/>
  <path d="M 234 245 L 248 251 L 248 377 L 234 371 Z" fill="#052F24" opacity="0.50"/>
  <path d="M 122 199 L 137 206" fill="none" stroke="#FFFFFF" stroke-width="2" opacity="0.15"/>
  <path d="M 236 251 L 246 255" fill="none" stroke="#FFFFFF" stroke-width="2" opacity="0.14"/>
  <path d="M 112 204 L 112 294" fill="none" stroke="#FFFFFF" stroke-width="5" stroke-linecap="round" opacity="0.13"/>
  <!-- 顶面封皮 -->
  <path d="M 256 110 L 414 182 L 256 254 L 98 182 Z" fill="url(#l3-top)" stroke="#1AB67C" stroke-width="12" stroke-linejoin="round"/>
  <path d="M 251 122 L 394 186" fill="none" stroke="#FFFFFF" stroke-width="4" stroke-linecap="round" opacity="0.28"/>
  <path d="M 118 185 L 252 245" fill="none" stroke="#FFFFFF" stroke-width="3" stroke-linecap="round" opacity="0.10"/>
  <!-- 书签飘带：从封皮右下边垂下 -->
  <path d="M 336 218 L 356 208 L 356 294 L 346 284 L 336 304 Z" fill="url(#l3-ribbon)"/>
  <path d="M 350 211 L 356 208 L 356 294 L 350 288 Z" fill="#5EA636" opacity="0.30"/>
  <!-- 封面机器人徽记：保持直立，避免等距投影压扁五官，缩小后仍清晰 -->
  {robot(256, 176, 0.70, stroke="#FFFFFF", sw=7.6, fill="none", eye_fill=LIME, eye_stroke="#073A2C", eye_sw=2.8, antenna_fill=LIME, mouth="line")}
"""
    return wrap_svg(
        "小绿书 Logo 03 · 方寸",
        "白底等距视角绿色厚书，封皮上直立印着白色简笔机器人徽记，书脊与书芯具有微 3D 体积。",
        defs,
        body,
    )


# ---------------------------------------------------------------------------
# 04 徽章 · 圆形书章
# ---------------------------------------------------------------------------


def logo_04() -> str:
    defs = """
    <linearGradient id="l4-ring" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#2BCB8E"/>
      <stop offset="0.5" stop-color="#149E6D"/>
      <stop offset="1" stop-color="#0A5E48"/>
    </linearGradient>
    <linearGradient id="l4-inner" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#FFFFFF"/>
      <stop offset="1" stop-color="#E4F7ED"/>
    </linearGradient>
    <linearGradient id="l4-page-l" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#DDF8E9"/>
      <stop offset="1" stop-color="#9BE0C1"/>
    </linearGradient>
    <linearGradient id="l4-page-r" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#EEFCF4"/>
      <stop offset="1" stop-color="#B5E9D0"/>
    </linearGradient>
    <linearGradient id="l4-cover" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#0F674F"/>
      <stop offset="1" stop-color="#07392C"/>
    </linearGradient>
    """
    body = f"""
  <circle cx="256" cy="262" r="172" fill="{INK}" opacity="0.07"/>
  <ellipse cx="256" cy="440" rx="118" ry="11" fill="{INK}" opacity="0.09"/>
  <circle cx="256" cy="256" r="174" fill="url(#l4-ring)"/>
  <!-- 外圈微 3D 高光与暗部 -->
  <path d="{arc_path(256, 256, 160, 202, 258)}" fill="none" stroke="#FFFFFF" stroke-width="7" stroke-linecap="round" opacity="0.30"/>
  <path d="{arc_path(256, 256, 161, 28, 82)}" fill="none" stroke="#06382B" stroke-width="8" stroke-linecap="round" opacity="0.26"/>
  <circle cx="256" cy="256" r="127" fill="#0A4A39" opacity="0.16"/>
  <circle cx="256" cy="256" r="124" fill="url(#l4-inner)"/>
  <!-- 机器人 -->
  <rect x="241" y="240" width="30" height="52" rx="10" fill="#CFF0DE" stroke="#0C4C39" stroke-width="6.5"/>
  {robot(256, 212, 0.98, stroke="#0C4C39", sw=7.0, fill="none", eye_fill=LIME, eye_stroke="#0C4C39", eye_sw=3.0, antenna_fill=LIME)}
  <!-- 打开的书：深绿底封 + 绿色书页 -->
  <path d="M 256 282 C 214 258 166 250 122 266 L 116 340 C 168 326 214 338 256 364 Z" fill="url(#l4-cover)"/>
  <path d="M 256 282 C 298 258 346 250 390 266 L 396 340 C 344 326 298 338 256 364 Z" fill="url(#l4-cover)"/>
  <path d="M 256 274 C 216 250 168 242 128 256 L 122 328 C 170 314 216 326 256 352 Z" fill="url(#l4-page-l)"/>
  <path d="M 256 274 C 296 250 344 242 384 256 L 390 328 C 342 314 296 326 256 352 Z" fill="url(#l4-page-r)"/>
  <path d="M 252 276 L 252 350" fill="none" stroke="#0B4B38" stroke-width="8" opacity="0.10"/>
  <path d="M 260 276 L 260 350" fill="none" stroke="#0B4B38" stroke-width="8" opacity="0.07"/>
  <path d="M 256 274 V 352" fill="none" stroke="#0B4B38" stroke-width="4.5" stroke-linecap="round"/>
  <g fill="none" stroke="#1E8A64" stroke-linecap="round" opacity="0.50" stroke-width="5">
    <path d="M 148 278 L 224 294"/>
    <path d="M 146 294 L 224 310"/>
    <path d="M 146 310 L 198 321"/>
    <path d="M 364 278 L 288 294"/>
    <path d="M 366 294 L 288 310"/>
    <path d="M 366 310 L 314 321"/>
  </g>
  <!-- 书签 -->
  <path d="M 250 350 H 262 V 378 L 256 372 L 250 378 Z" fill="{LIME}"/>
  <path d="M 259 350 H 262 V 378 L 256 372 Z" fill="#6AAE3F" opacity="0.35"/>
  <!-- 细内环收边 -->
  <circle cx="256" cy="256" r="124" fill="none" stroke="#0B4B38" stroke-width="2" opacity="0.18"/>
"""
    return wrap_svg(
        "小绿书 Logo 04 · 徽章",
        "白底绿色圆形徽章，奶白内盘中放置深绿简笔机器人与打开的绿色书本。",
        defs,
        body,
    )


# ---------------------------------------------------------------------------
# 05 斜读 · 绿皮书签
# ---------------------------------------------------------------------------


def logo_05() -> str:
    defs = """
    <linearGradient id="l5-cover" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#2FD392"/>
      <stop offset="0.46" stop-color="#15A672"/>
      <stop offset="1" stop-color="#0A6B50"/>
    </linearGradient>
    <linearGradient id="l5-spine" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0" stop-color="#052F24" stop-opacity="0.52"/>
      <stop offset="1" stop-color="#052F24" stop-opacity="0.10"/>
    </linearGradient>
    <linearGradient id="l5-pages" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#F8FFFA"/>
      <stop offset="1" stop-color="#C4EBD7"/>
    </linearGradient>
    <linearGradient id="l5-shine" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#FFFFFF" stop-opacity="0.26"/>
      <stop offset="0.5" stop-color="#FFFFFF" stop-opacity="0"/>
    </linearGradient>
    <linearGradient id="l5-ribbon" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0" stop-color="#D8FC9B"/>
      <stop offset="0.55" stop-color="#B9F26B"/>
      <stop offset="1" stop-color="#86D547"/>
    </linearGradient>
    <clipPath id="l5-clip">
      <rect x="128" y="100" width="228" height="302" rx="30"/>
    </clipPath>
    """
    body = f"""
  <ellipse cx="252" cy="448" rx="138" ry="14" fill="{INK}" opacity="0.10"/>
  <g transform="rotate(-8 256 272)">
    <!-- 封底、书芯、书签 -->
    <rect x="144" y="112" width="228" height="300" rx="30" fill="#0A4737"/>
    <rect x="141" y="108" width="228" height="300" rx="30" fill="url(#l5-pages)"/>
    <g stroke="#77C7A8" stroke-width="2.2" opacity="0.72">
      <path d="M 361 146 V 390"/>
      <path d="M 366 152 V 384"/>
    </g>
    <path d="M 299 366 H 324 V 455 L 311.5 443 L 299 455 Z" fill="url(#l5-ribbon)"/>
    <path d="M 319 366 H 324 V 455 L 311.5 443 L 319 434 Z" fill="#5EA636" opacity="0.30"/>
    <!-- 封面 -->
    <rect x="128" y="100" width="228" height="302" rx="30" fill="url(#l5-cover)"/>
    <g clip-path="url(#l5-clip)">
      <rect x="128" y="100" width="46" height="302" fill="url(#l5-spine)"/>
      <rect x="176" y="112" width="5" height="278" rx="2.5" fill="#FFFFFF" opacity="0.17"/>
      <path d="M 132 150 Q 132 106 178 102" fill="none" stroke="#FFFFFF" stroke-width="5" stroke-linecap="round" opacity="0.24"/>
    </g>
    <rect x="128" y="100" width="228" height="302" rx="30" fill="url(#l5-shine)"/>
    <rect x="150" y="122" width="184" height="258" rx="22" fill="none" stroke="#FFFFFF" stroke-width="2" opacity="0.15"/>
    <!-- 放大的机器人符号 -->
    {robot(246, 232, 1.32, stroke="#FFFFFF", sw=6.2, fill="none", eye_fill=LIME, eye_stroke="none", antenna_fill=LIME)}
    <!-- 标题暗示与四角星 -->
    <rect x="174" y="340" width="82" height="10" rx="5" fill="#FFFFFF" opacity="0.70"/>
    <rect x="174" y="357" width="52" height="10" rx="5" fill="#FFFFFF" opacity="0.42"/>
    <path d="M 304 334 C 306.5 343 309.5 346 318 348 C 309.5 350 306.5 353 304 362 C 301.5 353 298.5 350 290 348 C 298.5 346 301.5 343 304 334 Z" fill="{LIME}"/>
  </g>
"""
    return wrap_svg(
        "小绿书 Logo 05 · 斜读",
        "白底微倾斜的绿色书本，封面是放大的白色简笔机器人，青柠书签从书底垂出。",
        defs,
        body,
    )


# ---------------------------------------------------------------------------
# 06 叠层 · 三书塔
# ---------------------------------------------------------------------------


def slab(
    x: float,
    y: float,
    w: float,
    h: float,
    dx: float,
    dy: float,
    front_grad: str,
    top_grad: str,
    page_grad: str,
    *,
    shadow_under: tuple[float, float, float] | None = None,
) -> str:
    """斜投影书本厚板：顶面 + 右侧书芯 + 圆角书脊正面。"""
    rf = f"M {x + w} {y} L {x + w + dx} {y - dy} L {x + w + dx} {y + h - dy} L {x + w} {y + h} Z"
    tf = f"M {x} {y} L {x + w} {y} L {x + w + dx} {y - dy} L {x + dx} {y - dy} Z"
    parts = []
    if shadow_under:
        ux, uy, uw = shadow_under
        parts.append(
            f'<path d="M {ux} {y} L {ux + uw} {y} L {ux + uw + dx} {y - dy} L {ux + dx} {y - dy} Z" '
            f'fill="#052B21" opacity="0.28"/>'
        )
    parts.append(f'<path d="{rf}" fill="url(#{page_grad})" stroke="none"/>')
    # 书芯竖纹
    for k in (12, 24, 36, 47):
        if k < h - 6:
            parts.append(
                f'<path d="M {x + w + 4} {y + k} L {x + w + dx - 2} {y - dy + k + 4}" '
                f'stroke="#4FA989" stroke-width="2.4" opacity="0.45" fill="none"/>'
            )
    parts.append(
        f'<path d="{tf}" fill="url(#{top_grad})" stroke="url(#{top_grad})" '
        f'stroke-width="7" stroke-linejoin="round"/>'
    )
    parts.append(
        f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="13" fill="url(#{front_grad})"/>'
    )
    parts.append(
        f'<rect x="{x + 12}" y="{y + 10}" width="{w - 24}" height="{h - 20}" rx="9" '
        f'fill="none" stroke="#FFFFFF" stroke-width="2" opacity="0.11"/>'
    )
    return "".join(parts)


def logo_06() -> str:
    defs = """
    <linearGradient id="l6-f1" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#0D5643"/>
      <stop offset="1" stop-color="#07392C"/>
    </linearGradient>
    <linearGradient id="l6-t1" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0" stop-color="#0D5E4A"/>
      <stop offset="1" stop-color="#12775B"/>
    </linearGradient>
    <linearGradient id="l6-p1" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0" stop-color="#B9E7D2"/>
      <stop offset="1" stop-color="#8CD3B5"/>
    </linearGradient>
    <linearGradient id="l6-f2" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#0F7B5B"/>
      <stop offset="1" stop-color="#0A5A44"/>
    </linearGradient>
    <linearGradient id="l6-t2" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0" stop-color="#169B6F"/>
      <stop offset="1" stop-color="#22B681"/>
    </linearGradient>
    <linearGradient id="l6-p2" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0" stop-color="#D1F1E3"/>
      <stop offset="1" stop-color="#A4DFC5"/>
    </linearGradient>
    <linearGradient id="l6-f3" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#1DAA76"/>
      <stop offset="1" stop-color="#0F805C"/>
    </linearGradient>
    <linearGradient id="l6-t3" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0" stop-color="#2ACD8D"/>
      <stop offset="1" stop-color="#3BDB99"/>
    </linearGradient>
    <linearGradient id="l6-p3" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0" stop-color="#E9FBF2"/>
      <stop offset="1" stop-color="#C0ECD9"/>
    </linearGradient>
    <linearGradient id="l6-ribbon" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0" stop-color="#D8FC9B"/>
      <stop offset="0.55" stop-color="#B9F26B"/>
      <stop offset="1" stop-color="#85D447"/>
    </linearGradient>
    """
    body = f"""
  <ellipse cx="260" cy="374" rx="174" ry="22" fill="{INK}" opacity="0.10"/>
  <g transform="translate(-6 -18)">
    {slab(78, 330, 326, 58, 32, 24, "l6-f1", "l6-t1", "l6-p1")}
    {slab(92, 274, 330, 56, 32, 24, "l6-f2", "l6-t2", "l6-p2", shadow_under=(92, 330, 330))}
    {slab(84, 208, 310, 66, 32, 24, "l6-f3", "l6-t3", "l6-p3", shadow_under=(84, 274, 310))}
    <!-- 顶层封面的高光 -->
    <path d="M 126 191 L 411 191" fill="none" stroke="#FFFFFF" stroke-width="3" stroke-linecap="round" opacity="0.28"/>
    <!-- 顶层书脊上的机器人徽记，左右用短线和圆点平衡 -->
    {robot(239, 244, 0.52, stroke="#FFFFFF", sw=8.6, fill="none", eye_fill=LIME, eye_stroke="#08402F", eye_sw=2.2, antenna_fill=LIME)}
    <g fill="none" stroke="#FFFFFF" stroke-linecap="round" opacity="0.56">
      <path d="M 116 240 H 150" stroke-width="6"/>
      <path d="M 116 253 H 138" stroke-width="6" opacity="0.66"/>
      <path d="M 328 240 H 362" stroke-width="6"/>
      <path d="M 340 253 H 362" stroke-width="6" opacity="0.66"/>
    </g>
    <circle cx="178" cy="247" r="5" fill="{LIME}"/>
    <circle cx="300" cy="247" r="5" fill="{LIME}"/>
    <!-- 书签飘带从顶层书底垂落 -->
    <path d="M 291 260 H 313 V 312 L 302 301 L 291 312 Z" fill="url(#l6-ribbon)"/>
    <path d="M 308 260 H 313 V 312 L 302 301 L 308 295 Z" fill="#5EA636" opacity="0.30"/>
  </g>
"""
    return wrap_svg(
        "小绿书 Logo 06 · 叠层",
        "白底三本斜投影绿色书本层叠成塔，顶层书脊上有白色简笔机器人，强调效率与积累。",
        defs,
        body,
    )


# ---------------------------------------------------------------------------
# 07 书翼 · 翻页成翼
# ---------------------------------------------------------------------------


def logo_07() -> str:
    defs = """
    <linearGradient id="l7-outer" x1="0" y1="0" x2="0.8" y2="1">
      <stop offset="0" stop-color="#8FE68A"/>
      <stop offset="0.42" stop-color="#2DC283"/>
      <stop offset="1" stop-color="#0C825D"/>
    </linearGradient>
    <linearGradient id="l7-inner" x1="0" y1="0" x2="0.8" y2="1">
      <stop offset="0" stop-color="#E0FBA4"/>
      <stop offset="0.55" stop-color="#A8EC78"/>
      <stop offset="1" stop-color="#4CCF86"/>
    </linearGradient>
    <linearGradient id="l7-medal" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#2FD090"/>
      <stop offset="0.52" stop-color="#14A16E"/>
      <stop offset="1" stop-color="#0A664E"/>
    </linearGradient>
    <linearGradient id="l7-cover" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#0E634C"/>
      <stop offset="1" stop-color="#07392C"/>
    </linearGradient>
    <linearGradient id="l7-page-l" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#FFFFFF"/>
      <stop offset="1" stop-color="#C3EBD7"/>
    </linearGradient>
    <linearGradient id="l7-page-r" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#F2FDF7"/>
      <stop offset="1" stop-color="#B1E6CD"/>
    </linearGradient>
    <linearGradient id="l7-ribbon" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0" stop-color="#D8FC9B"/>
      <stop offset="0.6" stop-color="#B9F26B"/>
      <stop offset="1" stop-color="#8AD84A"/>
    </linearGradient>
    """
    body = f"""
  <ellipse cx="256" cy="398" rx="136" ry="14" fill="{INK}" opacity="0.10"/>
  <!-- 左翼：外侧大页 + 内侧青柠页 -->
  <path d="M 232 316 C 146 314 80 260 48 136 C 120 152 192 204 240 284 Z" fill="url(#l7-outer)"/>
  <path d="M 234 310 C 172 272 126 214 124 150 C 174 178 218 226 250 288 Z" fill="#073A2B" opacity="0.16" transform="translate(-2 5)"/>
  <path d="M 234 310 C 172 272 126 214 124 150 C 174 178 218 226 250 288 Z" fill="url(#l7-inner)"/>
  <path d="M 224 292 C 172 252 142 204 134 166" fill="none" stroke="#FFFFFF" stroke-width="3" stroke-linecap="round" opacity="0.36"/>
  <!-- 右翼：镜像 -->
  <path d="M 280 316 C 366 314 432 260 464 136 C 392 152 320 204 272 284 Z" fill="url(#l7-outer)"/>
  <path d="M 278 310 C 340 272 386 214 388 150 C 338 178 294 226 262 288 Z" fill="#073A2B" opacity="0.16" transform="translate(2 5)"/>
  <path d="M 278 310 C 340 272 386 214 388 150 C 338 178 294 226 262 288 Z" fill="url(#l7-inner)"/>
  <path d="M 288 292 C 340 252 370 204 378 166" fill="none" stroke="#FFFFFF" stroke-width="3" stroke-linecap="round" opacity="0.36"/>
  <!-- 中央机器人徽章：底部随后被书页盖住，形成从书中升起的意象 -->
  <circle cx="256" cy="214" r="95" fill="#FFFFFF"/>
  <circle cx="256" cy="214" r="86" fill="url(#l7-medal)"/>
  <path d="{arc_path(256, 214, 77, 202, 256)}" fill="none" stroke="#FFFFFF" stroke-width="6" stroke-linecap="round" opacity="0.26"/>
  <path d="{arc_path(256, 214, 79, 30, 78)}" fill="none" stroke="#06382B" stroke-width="7" stroke-linecap="round" opacity="0.24"/>
  {robot(256, 216, 0.92, stroke="#FFFFFF", sw=7.2, fill="none", eye_fill=LIME, eye_stroke="#073A2C", eye_sw=2.4, antenna_fill=LIME)}
  <!-- 绿色书封 -->
  <path d="M 256 306 C 210 280 158 272 104 288 L 96 362 C 156 346 210 360 256 388 Z" fill="url(#l7-cover)"/>
  <path d="M 256 306 C 302 280 354 272 408 288 L 416 362 C 356 346 302 360 256 388 Z" fill="url(#l7-cover)"/>
  <!-- 书页 -->
  <path d="M 256 294 C 212 270 162 262 112 278 L 104 350 C 160 334 212 348 256 376 Z" fill="url(#l7-page-l)"/>
  <path d="M 256 294 C 300 270 350 262 400 278 L 408 350 C 352 334 300 348 256 376 Z" fill="url(#l7-page-r)"/>
  <path d="M 252 296 L 252 372" fill="none" stroke="#0B4B38" stroke-width="9" opacity="0.09"/>
  <path d="M 260 296 L 260 372" fill="none" stroke="#0B4B38" stroke-width="9" opacity="0.07"/>
  <g fill="none" stroke="#2B9471" stroke-linecap="round" opacity="0.44" stroke-width="5.5">
    <path d="M 136 308 C 164 312 190 322 214 336"/>
    <path d="M 132 324 C 158 328 180 336 200 348"/>
    <path d="M 376 308 C 348 312 322 322 298 336"/>
    <path d="M 380 324 C 354 328 332 336 312 348"/>
  </g>
  <path d="M 256 296 V 376" fill="none" stroke="#0A4938" stroke-width="5" stroke-linecap="round"/>
  <!-- 书签 -->
  <path d="M 250 374 H 262 V 400 L 256 394 L 250 400 Z" fill="url(#l7-ribbon)"/>
  <path d="M 259 374 H 262 V 400 L 256 394 Z" fill="#62A83A" opacity="0.32"/>
"""
    return wrap_svg(
        "小绿书 Logo 07 · 书翼",
        "白底绿色打开的书本，两翼由翻飞的书页构成，中央圆形徽章内是白色简笔机器人。",
        defs,
        body,
    )


# ---------------------------------------------------------------------------
# 08 极简 · 一笔线稿
# ---------------------------------------------------------------------------


def logo_08() -> str:
    defs = f"""
    <linearGradient id="l8-line" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#1FBE83"/>
      <stop offset="0.55" stop-color="#0E7C5C"/>
      <stop offset="1" stop-color="#0A4E3C"/>
    </linearGradient>
    <linearGradient id="l8-ribbon" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#CFF994"/>
      <stop offset="1" stop-color="#9BE555"/>
    </linearGradient>
    <linearGradient id="l8-cover" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#F1FBF6"/>
      <stop offset="1" stop-color="#D5F0E2"/>
    </linearGradient>
    """
    body = f"""
  <ellipse cx="262" cy="428" rx="128" ry="12" fill="{INK}" opacity="0.06"/>
  <!-- 错位底板：只做轻微“纸片挤出”，保持极简线稿气质 -->
  <rect x="173" y="110" width="204" height="292" rx="26" fill="#C4EAD6"/>
  <!-- 后层书芯轮廓 -->
  <rect x="166" y="98" width="204" height="292" rx="26" fill="#FFFFFF" stroke="#1BA875" stroke-width="9"/>
  <g stroke="#6CC1A1" stroke-width="3" stroke-linecap="round" opacity="0.72">
    <path d="M 361 136 V 370"/>
    <path d="M 367 142 V 364"/>
  </g>
  <!-- 前层封面轮廓：仍以线稿为主，仅铺一层极浅薄荷绿表明“绿色书本” -->
  <rect x="150" y="108" width="204" height="292" rx="26" fill="url(#l8-cover)" stroke="url(#l8-line)" stroke-width="11"/>
  <!-- 书脊线与竹节 -->
  <path d="M 180 130 V 378" fill="none" stroke="url(#l8-line)" stroke-width="8" stroke-linecap="round"/>
  <g fill="none" stroke="url(#l8-line)" stroke-width="7" stroke-linecap="round">
    <path d="M 157 164 H 180"/>
    <path d="M 157 352 H 180"/>
  </g>
  <!-- 机器人线稿 -->
  {robot(262, 248, 1.05, stroke="#0B5542", sw=7.0, fill="none", eye_fill=LIME, eye_stroke="#0B5542", eye_sw=3.0, antenna_fill=LIME)}
  <!-- 封面下部短线 -->
  <g fill="none" stroke="#0E7C5C" stroke-linecap="round" opacity="0.28">
    <path d="M 200 340 H 266" stroke-width="8"/>
    <path d="M 200 356 H 242" stroke-width="8" opacity="0.72"/>
  </g>
  <!-- 唯一的大面积亮色：青柠书签，用绿色描边呼应线稿 -->
  <path d="M 303 388 H 324 V 438 L 313.5 428 L 303 438 Z" fill="url(#l8-ribbon)" stroke="#0B5542" stroke-width="6.5" stroke-linejoin="round"/>
"""
    return wrap_svg(
        "小绿书 Logo 08 · 一笔线稿",
        "白底极简绿色线稿书本与简笔机器人，封面铺极浅薄荷绿，仅以错位底板和青柠书签作微 3D 点缀。",
        defs,
        body,
    )


# ---------------------------------------------------------------------------
# 09 环抱 · 书页成环
# ---------------------------------------------------------------------------


def logo_09() -> str:
    defs = """
    <linearGradient id="l9-cover-l" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#0F8C62"/>
      <stop offset="1" stop-color="#0A5B46"/>
    </linearGradient>
    <linearGradient id="l9-cover-r" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#2BC98C"/>
      <stop offset="0.55" stop-color="#16A270"/>
      <stop offset="1" stop-color="#0E7D5B"/>
    </linearGradient>
    <linearGradient id="l9-pages-l" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#D4F3E2"/>
      <stop offset="1" stop-color="#98DEC0"/>
    </linearGradient>
    <linearGradient id="l9-pages-r" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#F0FDF7"/>
      <stop offset="1" stop-color="#BCECD4"/>
    </linearGradient>
    <linearGradient id="l9-ribbon" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#D6FB96"/>
      <stop offset="1" stop-color="#A5E95F"/>
    </linearGradient>
    """
    cx, cy = 256, 252
    left_cover = annular_sector(cx, cy, 166, 128, 96, 264)
    right_cover = annular_sector(cx, cy, 166, 128, -84, 84)
    left_pages = annular_sector(cx, cy, 132, 104, 99, 261)
    right_pages = annular_sector(cx, cy, 132, 104, -81, 81)
    body = f"""
  <ellipse cx="256" cy="442" rx="116" ry="11" fill="{INK}" opacity="0.10"/>
  <g transform="translate(0 6)" opacity="0.07">
    <path d="{left_cover}" fill="{INK}" stroke="{INK}" stroke-width="10" stroke-linejoin="round" stroke-linecap="round"/>
    <path d="{right_cover}" fill="{INK}" stroke="{INK}" stroke-width="10" stroke-linejoin="round" stroke-linecap="round"/>
  </g>
  <!-- 左半环 -->
  <path d="{left_cover}" fill="url(#l9-cover-l)" stroke="url(#l9-cover-l)" stroke-width="10" stroke-linejoin="round" stroke-linecap="round"/>
  <path d="{left_pages}" fill="url(#l9-pages-l)" stroke="url(#l9-pages-l)" stroke-width="8" stroke-linejoin="round" stroke-linecap="round"/>
  <!-- 右半环 -->
  <path d="{right_cover}" fill="url(#l9-cover-r)" stroke="url(#l9-cover-r)" stroke-width="10" stroke-linejoin="round" stroke-linecap="round"/>
  <path d="{right_pages}" fill="url(#l9-pages-r)" stroke="url(#l9-pages-r)" stroke-width="8" stroke-linejoin="round" stroke-linecap="round"/>
  <!-- 书页层线 -->
  <g fill="none" stroke="#4EAD8B" stroke-linecap="round" opacity="0.55">
    <path d="{arc_path(cx, cy, 121.5, 104, 256)}" stroke-width="3"/>
    <path d="{arc_path(cx, cy, 112.5, 108, 252)}" stroke-width="3" opacity="0.8"/>
    <path d="{arc_path(cx, cy, 121.5, -76, 76)}" stroke-width="3"/>
    <path d="{arc_path(cx, cy, 112.5, -72, 72)}" stroke-width="3" opacity="0.8"/>
  </g>
  <path d="{arc_path(cx, cy, 128.5, 106, 254)}" fill="none" stroke="#FFFFFF" stroke-width="2.5" stroke-linecap="round" opacity="0.55"/>
  <path d="{arc_path(cx, cy, 128.5, -74, 74)}" fill="none" stroke="#FFFFFF" stroke-width="2.5" stroke-linecap="round" opacity="0.55"/>
  <!-- 书封高光与暗部 -->
  <path d="{arc_path(cx, cy, 151, 202, 252)}" fill="none" stroke="#FFFFFF" stroke-width="6" stroke-linecap="round" opacity="0.20"/>
  <path d="{arc_path(cx, cy, 152, -72, -18)}" fill="none" stroke="#FFFFFF" stroke-width="6" stroke-linecap="round" opacity="0.28"/>
  <path d="{arc_path(cx, cy, 152, 34, 78)}" fill="none" stroke="#06382B" stroke-width="7" stroke-linecap="round" opacity="0.22"/>
  <path d="{arc_path(cx, cy, 145, 128, 166)}" fill="none" stroke="#FFFFFF" stroke-width="5" stroke-linecap="round" opacity="0.24"/>
  <path d="{arc_path(cx, cy, 145, 14, 52)}" fill="none" stroke="#FFFFFF" stroke-width="5" stroke-linecap="round" opacity="0.26"/>
  <!-- 顶部合页圆点与底部书签，让环形明确读作一本书 -->
  <circle cx="256" cy="84" r="8.5" fill="{LIME}" stroke="#0A4B39" stroke-width="4"/>
  <path d="M 249 342 H 263 V 414 L 256 406 L 249 414 Z" fill="url(#l9-ribbon)"/>
  <path d="M 260 342 H 263 V 414 L 256 406 Z" fill="#62A83A" opacity="0.34"/>
  <!-- 环心机器人 -->
  {robot(256, 252, 1.02, stroke="#0B4B38", sw=7.2, fill="none", eye_fill=LIME, eye_stroke="#0B4B38", eye_sw=3.0, antenna_fill=LIME)}
"""
    return wrap_svg(
        "小绿书 Logo 09 · 环抱",
        "白底两册绿色书页弯成环形合抱中央的简笔机器人，带书签与合页圆点。",
        defs,
        body,
    )


# ---------------------------------------------------------------------------
# 10 对话 · 气泡绿书
# ---------------------------------------------------------------------------


def logo_10() -> str:
    defs = """
    <linearGradient id="l10-cover" gradientUnits="userSpaceOnUse" x1="140" y1="110" x2="386" y2="420">
      <stop offset="0" stop-color="#33D694"/>
      <stop offset="0.5" stop-color="#16A672"/>
      <stop offset="1" stop-color="#0B6B50"/>
    </linearGradient>
    <linearGradient id="l10-pages" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#FFFFFF"/>
      <stop offset="0.55" stop-color="#E2F7EC"/>
      <stop offset="1" stop-color="#B8E8D0"/>
    </linearGradient>
    <linearGradient id="l10-shine" gradientUnits="userSpaceOnUse" x1="130" y1="104" x2="330" y2="330">
      <stop offset="0" stop-color="#FFFFFF" stop-opacity="0.26"/>
      <stop offset="0.55" stop-color="#FFFFFF" stop-opacity="0"/>
    </linearGradient>
    """
    body = f"""
  <ellipse cx="264" cy="440" rx="140" ry="13" fill="{INK}" opacity="0.09"/>
  <!-- 后层书芯 -->
  <rect x="136" y="116" width="264" height="282" rx="46" fill="url(#l10-pages)"/>
  <g stroke="#74C6A7" stroke-width="2.5" stroke-linecap="round" opacity="0.66">
    <path d="M 392 160 V 364"/>
    <path d="M 397 170 V 354"/>
  </g>
  <!-- 封面 + 对话气泡尾巴，共用同一 userSpace 渐变以避免接缝 -->
  <rect x="122" y="104" width="264" height="282" rx="46" fill="url(#l10-cover)"/>
  <path d="M 176 364 L 138 438 Q 132 451 146 445 L 240 380 Z" fill="url(#l10-cover)"/>
  <path d="M 166 388 L 239 332" fill="none" stroke="#073A2B" stroke-width="10" opacity="0.08"/>
  <!-- 左上高光与内框 -->
  <rect x="122" y="104" width="264" height="282" rx="46" fill="url(#l10-shine)"/>
  <path d="M 146 160 Q 146 126 180 122" fill="none" stroke="#FFFFFF" stroke-width="5" stroke-linecap="round" opacity="0.30"/>
  <rect x="144" y="126" width="220" height="238" rx="32" fill="none" stroke="#FFFFFF" stroke-width="2" opacity="0.15"/>
  <!-- 机器人主符号 -->
  {robot(252, 236, 1.2, stroke="#FFFFFF", sw=6.5, fill="none", eye_fill=LIME, eye_stroke="none", antenna_fill=LIME)}
  <!-- 三个“输入中”圆点：把书本、机器人与对话气泡三种语义收在一起 -->
  <circle cx="224" cy="342" r="8" fill="{LIME}"/>
  <circle cx="252" cy="342" r="8" fill="#FFFFFF" opacity="0.72"/>
  <circle cx="280" cy="342" r="8" fill="#FFFFFF" opacity="0.72"/>
"""
    return wrap_svg(
        "小绿书 Logo 10 · 对话",
        "白底绿色圆角书本，封面融合对话气泡尾巴，机器人下方是三个输入中圆点，适合信息终端产品。",
        defs,
        body,
    )


# ---------------------------------------------------------------------------
# 方案数据与展示页
# ---------------------------------------------------------------------------

LOGOS = [
    {
        "num": "01",
        "slug": "01-upright-cover",
        "name": "立书",
        "sub": "封面经典",
        "tags": ["经典", "书脊结构", "柔和渐变"],
        "summary": "直立的绿色精装书，左侧深色书脊与右下错位的书芯构成克制的厚度；白色简笔机器人直接画在封面上，青柠书签从书底垂出，是最稳妥、最像“正式品牌标志”的一版。",
        "palette": ["#2DD190", "#0A6B50", "#B9F26B"],
        "fn": logo_01,
    },
    {
        "num": "02",
        "slug": "02-open-book-bot",
        "name": "开卷",
        "sub": "机器人探头",
        "tags": ["叙事感", "对称", "层叠书页"],
        "summary": "绿色书本向两侧摊开，机器人从书脊中探出头，颈部被书页自然遮住；四层由深到浅的书页边线表现出厚度，整体亲和、有“助手陪你阅读”的故事性。",
        "palette": ["#14A06D", "#D6F0E2", "#B9F26B"],
        "fn": logo_02,
    },
    {
        "num": "03",
        "slug": "03-isometric-cube",
        "name": "方寸",
        "sub": "等距书砖",
        "tags": ["等距 3D", "几何", "强识别"],
        "summary": "把厚书抽象成一块等距视角的“书砖”：顶面是绿色封皮，左面是带竹节的书脊，右面是浅绿书芯；白色机器人徽记直立在封皮中央，不做投影变形，缩小后五官依然清楚，体块感和系列延展性最好。",
        "palette": ["#35D493", "#0E6E56", "#E3F7EE"],
        "fn": logo_03,
    },
    {
        "num": "04",
        "slug": "04-circular-seal",
        "name": "徽章",
        "sub": "圆形书章",
        "tags": ["徽章", "高对比", "应用图标"],
        "summary": "绿色渐变圆章包裹奶白内盘，机器人端坐在打开的绿色书本上方，整体像一枚认证印章或 App 图标。缩到 32px 仍能辨认出圆形轮廓、机器人和书页三层结构。",
        "palette": ["#2BCB8E", "#0A5E48", "#E6F8EE"],
        "fn": logo_04,
    },
    {
        "num": "05",
        "slug": "05-tilted-ribbon",
        "name": "斜读",
        "sub": "绿皮书签",
        "tags": ["动感", "大机器人", "青柠飘带"],
        "summary": "书本逆时针倾斜 8 度，打破正面站立的呆板；封面机器人放大到 1.32 倍成为绝对主角，深绿书脊与从书底探出的青柠长书签让轮廓更有节奏。",
        "palette": ["#2FD392", "#0A6B50", "#D8FC9B"],
        "fn": logo_05,
    },
    {
        "num": "06",
        "slug": "06-book-stack",
        "name": "叠层",
        "sub": "三书塔",
        "tags": ["斜投影", "层叠", "效率隐喻"],
        "summary": "三本厚书以斜投影方式自下而上堆叠，颜色由深林绿过渡到明亮翡翠绿，寓意知识积累与效率提升。机器人作为白色小徽记落在顶层书脊，体量克制、不抢体块。",
        "palette": ["#2ACD8D", "#0F7B5B", "#B9F26B"],
        "fn": logo_06,
    },
    {
        "num": "07",
        "slug": "07-page-wings",
        "name": "书翼",
        "sub": "翻页成翼",
        "tags": ["对称徽记", "羽翼", "轻盈"],
        "summary": "摊开的绿色书本向两侧翻飞出四片书页，像一对翅膀托起中央的机器人圆章；林绿大翼与青柠内翼分层叠压，是十款里轮廓最舒展、品牌感最强的一版。",
        "palette": ["#8FE68A", "#0C825D", "#E0FBA4"],
        "fn": logo_07,
    },
    {
        "num": "08",
        "slug": "08-line-art",
        "name": "一笔线稿",
        "sub": "极简描边",
        "tags": ["线稿", "极简", "单色友好"],
        "summary": "只用圆头描边勾勒书本与机器人，封面只铺一层极浅的薄荷绿，保留“绿色书本”的语义但不堆叠色块；靠错位底板和青柠书签提供轻微的纸片挤出感。最容易做单色印刷、刺绣或小尺寸界面图标。",
        "palette": ["#1FBE83", "#0B5542", "#C4EAD6"],
        "fn": logo_08,
    },
    {
        "num": "09",
        "slug": "09-page-loop",
        "name": "环抱",
        "sub": "书页成环",
        "tags": ["环形构图", "合页", "信息闭环"],
        "summary": "两册绿色书页弯成半个圆环，在顶部和底部留出合页缝隙，像双手环抱中央的机器人；书页层线沿弧线延伸，顶部青柠圆点与底部书签让抽象环形重新落回“书”的语义。",
        "palette": ["#2BC98C", "#0A5B46", "#B9F26B"],
        "fn": logo_09,
    },
    {
        "num": "10",
        "slug": "10-chat-book",
        "name": "对话",
        "sub": "气泡绿书",
        "tags": ["产品语义", "圆角", "对话气泡"],
        "summary": "绿色圆角书封同时是一只对话气泡，左下角的气泡尾巴自然融入书底；机器人下方三个“输入中”圆点，把书、机器人和信息对话三种含义收进一个安静、现代的轮廓里。",
        "palette": ["#33D694", "#0B6B50", "#B9F26B"],
        "fn": logo_10,
    },
]


def build_gallery() -> str:
    cards = []
    for item in LOGOS:
        chips = "".join(
            f'<span class="chip" style="background:{c}" title="{c}"></span>' for c in item["palette"]
        )
        tags = "".join(f'<span class="tag">{t}</span>' for t in item["tags"])
        href = f"svg/{item['slug']}.svg"
        cards.append(
            f"""
      <article class="card" data-index="{item['num']}">
        <a class="stage" href="{href}" target="_blank" rel="noopener" aria-label="查看{html.escape(item['name'])}原图">
          <img src="{href}" alt="小绿书 Logo {item['num']}：{html.escape(item['name'])}" width="512" height="512" loading="lazy"/>
        </a>
        <div class="info">
          <div class="meta">
            <span class="num">{item['num']}</span>
            <div class="title">
              <h2>{html.escape(item['name'])}<small>{html.escape(item['sub'])}</small></h2>
            </div>
          </div>
          <div class="tags">{tags}</div>
          <p>{html.escape(item['summary'])}</p>
          <div class="foot">
            <div class="palette" aria-label="主色板">{chips}<code>{item['palette'][1]}</code></div>
            <div class="actions">
              <a class="btn ghost" href="{href}" target="_blank" rel="noopener">查看原图</a>
              <a class="btn solid" href="{href}" download>下载 SVG</a>
            </div>
          </div>
        </div>
      </article>"""
        )

    cards_html = "\n".join(cards)
    data_json = json.dumps(
        [
            {"num": i["num"], "name": i["name"], "file": f"svg/{i['slug']}.svg"}
            for i in LOGOS
        ],
        ensure_ascii=False,
    )
    return f"""<!DOCTYPE html>
<html lang="zh-CN">
<head>
  <meta charset="UTF-8"/>
  <meta name="viewport" content="width=device-width, initial-scale=1.0"/>
  <title>小绿书 · 十款 Logo 概念提案</title>
  <style>
    :root {{
      --ink: #0B3D2E;
      --forest: #0E5C45;
      --green: #14A06D;
      --emerald: #25C386;
      --lime: #B9F26B;
      --mint: #E8F7EF;
      --paper: #F4F8F5;
      --line: #E0ECE5;
      --muted: #5E756A;
      --soft: #8AA096;
      --radius: 24px;
    }}
    * {{ box-sizing: border-box; }}
    html {{ scroll-behavior: smooth; }}
    body {{
      margin: 0;
      color: var(--ink);
      background:
        radial-gradient(1100px 520px at 88% -6%, rgba(185, 242, 107, .22), transparent 62%),
        radial-gradient(900px 480px at -8% 18%, rgba(37, 195, 134, .12), transparent 60%),
        var(--paper);
      font-family: "PingFang SC", "Microsoft YaHei", "Noto Sans SC", "Source Han Sans SC", system-ui, sans-serif;
      -webkit-font-smoothing: antialiased;
      line-height: 1.65;
    }}
    .wrap {{ width: min(1280px, calc(100% - 48px)); margin: 0 auto; }}
    header {{ padding: 58px 0 30px; }}
    .eyebrow {{
      display: inline-flex; align-items: center; gap: 10px;
      font: 600 12px/1 ui-monospace, "SFMono-Regular", Consolas, monospace;
      letter-spacing: .18em; text-transform: uppercase; color: var(--forest);
      padding: 8px 12px; border: 1px solid rgba(14, 92, 69, .18); border-radius: 999px;
      background: rgba(255, 255, 255, .7);
    }}
    .eyebrow i {{ width: 7px; height: 7px; border-radius: 50%; background: var(--emerald); display: inline-block; }}
    h1 {{
      margin: 22px 0 16px;
      font-family: "Noto Serif SC", "Songti SC", "STSong", "SimSun", Georgia, serif;
      font-weight: 700; font-size: clamp(38px, 5.4vw, 70px); line-height: 1.12; letter-spacing: -.02em;
    }}
    h1 em {{ font-style: normal; color: var(--green); position: relative; white-space: nowrap; }}
    h1 em::after {{
      content: ""; position: absolute; left: 2px; right: 2px; bottom: 6px; height: 10px;
      background: var(--lime); z-index: -1; border-radius: 4px; opacity: .8;
    }}
    .lede {{ max-width: 760px; margin: 0; color: #3E5A4D; font-size: 16.5px; }}
    .specs {{
      display: flex; flex-wrap: wrap; gap: 10px; margin-top: 26px;
    }}
    .spec {{
      display: inline-flex; align-items: center; gap: 8px;
      padding: 9px 14px; border-radius: 12px; background: #fff; border: 1px solid var(--line);
      font-size: 13px; color: #385647; box-shadow: 0 4px 14px rgba(11, 61, 46, .035);
    }}
    .spec b {{ font-weight: 700; color: var(--ink); }}
    .spec .dot {{ width: 10px; height: 10px; border-radius: 3px; background: #fff; border: 1px solid #C8D9D0; }}
    .rule {{
      height: 1px; background: linear-gradient(90deg, rgba(11,61,46,.22), rgba(11,61,46,.06) 55%, transparent);
      margin: 8px 0 30px;
    }}
    .grid {{
      display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 22px;
      padding-bottom: 24px;
    }}
    .card {{
      display: grid; grid-template-columns: 264px minmax(0, 1fr);
      background: #fff; border: 1px solid var(--line); border-radius: var(--radius);
      padding: 16px; gap: 20px; align-items: stretch;
      box-shadow: 0 10px 30px rgba(11, 61, 46, .045);
      transition: transform .25s ease, box-shadow .25s ease, border-color .25s ease;
    }}
    .card:hover {{ transform: translateY(-3px); border-color: #C9E2D5; box-shadow: 0 18px 40px rgba(11, 61, 46, .09); }}
    .stage {{
      display: block; background: #FFFFFF; border-radius: 16px; overflow: hidden;
      align-self: center; aspect-ratio: 1 / 1; border: 1px solid #EDF4F0;
    }}
    .stage img {{ display: block; width: 100%; height: 100%; object-fit: contain; background: #FFFFFF; }}
    .info {{ display: flex; flex-direction: column; min-width: 0; padding: 6px 6px 4px 0; }}
    .meta {{ display: flex; align-items: center; gap: 12px; }}
    .num {{
      flex: 0 0 auto; width: 40px; height: 40px; border-radius: 13px;
      display: grid; place-items: center;
      font: 700 13px/1 ui-monospace, "SFMono-Regular", Consolas, monospace;
      color: var(--ink); background: var(--mint); border: 1px solid #CDEBDD;
    }}
    h2 {{ margin: 0; font-size: 23px; line-height: 1.15; letter-spacing: .01em; font-weight: 700; }}
    h2 small {{ margin-left: 8px; font-size: 12.5px; font-weight: 500; color: var(--muted); letter-spacing: .02em; }}
    .tags {{ display: flex; flex-wrap: wrap; gap: 6px; margin-top: 12px; }}
    .tag {{
      font-size: 11.5px; line-height: 1; padding: 6px 9px; border-radius: 999px;
      color: var(--forest); background: #F2F9F5; border: 1px solid #DCEFE5;
    }}
    .info p {{ margin: 12px 0 16px; font-size: 13.4px; line-height: 1.72; color: #4A6357; }}
    .foot {{ margin-top: auto; display: flex; align-items: center; justify-content: space-between; gap: 10px; flex-wrap: wrap; }}
    .palette {{ display: flex; align-items: center; gap: 6px; }}
    .chip {{ width: 17px; height: 17px; border-radius: 50%; border: 2px solid #fff; box-shadow: 0 0 0 1px var(--line); }}
    .palette code {{ margin-left: 4px; font: 600 11px/1 ui-monospace, Consolas, monospace; color: var(--soft); letter-spacing: .02em; }}
    .actions {{ display: flex; gap: 7px; }}
    .btn {{
      display: inline-flex; align-items: center; justify-content: center; height: 32px; padding: 0 12px;
      border-radius: 10px; font-size: 12.5px; font-weight: 600; text-decoration: none;
      transition: background .2s ease, color .2s ease, border-color .2s ease, transform .2s ease;
    }}
    .btn.ghost {{ color: var(--forest); border: 1px solid #D5E7DD; background: #fff; }}
    .btn.ghost:hover {{ background: #F3FAF6; border-color: #BBDCCB; }}
    .btn.solid {{ color: #fff; background: var(--forest); border: 1px solid var(--forest); }}
    .btn.solid:hover {{ background: #0A4A38; border-color: #0A4A38; transform: translateY(-1px); }}
    .notes {{
      display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 16px;
      margin: 10px 0 34px;
    }}
    .note {{ background: rgba(255,255,255,.72); border: 1px solid var(--line); border-radius: 18px; padding: 18px 20px; }}
    .note h3 {{ margin: 0 0 6px; font-size: 14px; letter-spacing: .02em; }}
    .note p {{ margin: 0; font-size: 12.8px; line-height: 1.7; color: var(--muted); }}
    footer {{ padding: 10px 0 44px; color: var(--soft); font-size: 12.5px; display: flex; justify-content: space-between; gap: 16px; flex-wrap: wrap; }}
    footer code {{ font-family: ui-monospace, Consolas, monospace; color: var(--muted); }}
    @media (max-width: 1120px) {{
      .card {{ grid-template-columns: 220px minmax(0, 1fr); gap: 16px; }}
      .info p {{ font-size: 13px; }}
    }}
    @media (max-width: 920px) {{
      .grid {{ grid-template-columns: 1fr; }}
      .card {{ grid-template-columns: 240px minmax(0, 1fr); }}
      .notes {{ grid-template-columns: 1fr; }}
    }}
    @media (max-width: 620px) {{
      .wrap {{ width: min(100% - 28px, 1280px); }}
      header {{ padding-top: 36px; }}
      .card {{ grid-template-columns: 1fr; }}
      .stage {{ max-width: 320px; margin: 0 auto; width: 100%; }}
      .info {{ padding: 0 4px 4px; }}
    }}
    @media print {{
      body {{ background: #fff; }}
      .card {{ break-inside: avoid; box-shadow: none; }}
      .actions {{ display: none; }}
    }}
  </style>
</head>
<body>
  <div class="wrap">
    <header>
      <span class="eyebrow"><i></i>Xiaolvshu · Brand Exploration · 2026</span>
      <h1>小绿书 · 十款 <em>Logo</em> 概念提案</h1>
      <p class="lede">围绕“绿色书本 + 简笔机器人”两个核心母题，用纯 SVG 代码手写十种构图：统一白底、平面设计语言、克制的渐变与错位体块制造微 3D 体积。每一款均可独立缩放、无损输出。</p>
      <div class="specs">
        <span class="spec"><span class="dot"></span><b>白底</b> #FFFFFF</span>
        <span class="spec"><b>10 款</b> 独立方案</span>
        <span class="spec"><b>512 × 512</b> viewBox 矢量画布</span>
        <span class="spec"><b>纯代码</b> 手写 SVG，无位图、无生图模型</span>
        <span class="spec"><b>脚本</b> <code>scripts/generate_logos.py</code></span>
      </div>
    </header>
    <div class="rule"></div>
    <main>
      <section class="grid" aria-label="十款 Logo 方案">
{cards_html}
      </section>
      <section class="notes" aria-label="设计说明">
        <div class="note">
          <h3>统一的设计基线</h3>
          <p>十款方案共享同一组森林绿、翡翠绿、薄荷绿与青柠点缀色；绿色书本负责“知识 / 阅读”，白色或深绿简笔机器人负责“智能助手”，所有造型都控制在 2–3 层明暗关系内，避免厚重拟物。</p>
        </div>
        <div class="note">
          <h3>微 3D 的实现方式</h3>
          <p>不使用位图阴影或滤镜堆叠：体积来自书脊明暗条、向右下错位的书芯、层叠页边、斜投影体块以及局部45°高光。渐变只承担受光方向提示，放大后仍是干净的矢量面。</p>
        </div>
        <div class="note">
          <h3>使用与修改建议</h3>
          <p>Logo 本身均为图形标，未把中英文标准字烘焙进 SVG，方便后续单独设计字标。缩小到 24–32px 时优先选择 03、04、05、08、10；需要单色印刷或刺绣时优先选择 08 的线稿结构。</p>
        </div>
      </section>
    </main>
    <footer>
      <span>小绿书 Xiaolvshu · Logo 概念稿 · 所有图形均为原创纯矢量代码生成</span>
      <span><code>logos/svg/01…10.svg</code> · 重新生成：<code>python scripts/generate_logos.py</code></span>
    </footer>
  </div>
  <!-- 方案索引（供自动化脚本或后续页面读取）：{html.escape(data_json)} -->
</body>
</html>
"""


def main() -> None:
    SVG_DIR.mkdir(parents=True, exist_ok=True)
    for item in LOGOS:
        svg = item["fn"]()
        (SVG_DIR / f"{item['slug']}.svg").write_text(svg, encoding="utf-8")
    (OUT_DIR / "index.html").write_text(build_gallery(), encoding="utf-8")
    print(f"Generated {len(LOGOS)} SVG files in {SVG_DIR}")
    print(f"Gallery: {OUT_DIR / 'index.html'}")


if __name__ == "__main__":
    main()
