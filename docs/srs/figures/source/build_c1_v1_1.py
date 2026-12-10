"""Build figure 1 (C1 context) for SRS-T02 v1.1 from the same layout as SRS-v1.1-C1-context.drawio.

PyMuPDF shapes Thai text with HarfBuzz, so tone marks sit correctly (Pillow without raqm does not).
Run:  python build_c1_v1_1.py  ->  ../SRS-v1.1-C1.png
"""
import math
import os
from pathlib import Path

import pymupdf

HERE = Path(__file__).resolve().parent
OUT = HERE.parent / 'SRS-v1.1-C1.png'
FONTS = Path(os.environ['LOCALAPPDATA']) / 'Microsoft/Windows/Fonts'
INK = (0x10 / 255, 0x25 / 255, 0x3F / 255)
FILL = (0xDC / 255, 0xE4 / 255, 0xEE / 255)
GREY = (0xF5 / 255, 0xF5 / 255, 0xF5 / 255)
WHITE = (1, 1, 1)
W, H = 980, 720

CSS = """
@font-face {font-family: sarabun; src: url("THSarabunNew.ttf");}
@font-face {font-family: sarabun; font-weight: bold; src: url("THSarabunNew Bold.ttf");}
* {font-family: sarabun; color: #000; margin: 0; padding: 0;}
p {text-align: center; line-height: 1.05; font-size: 20px;}
b {font-size: 24px;}
.sys b {font-size: 26px;}
.t {font-size: 20px;}
"""
ARCH = pymupdf.Archive(str(FONTS))
LABEL_FONT = pymupdf.Font(fontfile=str(FONTS / 'THSarabunNew.ttf'))

# name: (x, y, w, h, fill, dashed, thick, html)
BOXES = {
    'bank': (20, 20, 240, 230, GREY, True, 2,
             '<b>บัญชีธนาคารของร้าน /<br>แอปธนาคาร</b><br>[ระบบภายนอก]<br><br>รับเงินโอนจาก QR ของร้าน<br>ไม่มี API เชื่อมกับระบบ'),
    'staff': (370, 20, 240, 230, WHITE, False, 2,
              '<b>พนักงาน</b><br>[บุคคล · 4 คน]<br><br>ขาย รับและย้ายสินค้า<br>ตรวจนับ เปลี่ยน/เคลม<br>แนบและตรวจสลิป'),
    'manager': (720, 20, 240, 230, WHITE, False, 2,
                '<b>ผู้จัดการ</b><br>[บุคคล · 1 คน]<br><br>ทำงานของพนักงานได้<br>อนุมัติ ตั้งค่า QR และราคา<br>ดูรายงาน จ่ายผู้ขาย'),
    'customer': (20, 400, 240, 230, WHITE, True, 2,
                 '<b>ลูกค้า</b><br>[บุคคลภายนอก]<br><br>ซื้อสินค้า ชำระเงินสด<br>หรือโอนผ่าน QR ของร้าน<br>ไม่มีบัญชีในระบบ'),
    'system': (370, 400, 240, 230, FILL, False, 3,
               '<b>F.T. พัฒนา Cloud RMS</b><br>[ระบบซอฟต์แวร์]<br><br>ขายหน้าร้าน สต็อกกล่อง/เชลฟ์<br>เปลี่ยน/เคลม ตรวจสลิปด้วยคน<br>ปิดรอบ 17:00 น. รายงาน'),
    'supplier': (720, 400, 240, 230, WHITE, True, 2,
                 '<b>ผู้ขาย (Supplier)</b><br>[องค์กรภายนอก]<br><br>ส่งสินค้า รับสินค้าเคลม<br>แจ้งผลหักบิล/คืนเงิน<br>ไม่มีบัญชีในระบบ'),
}

# (start, end, label html, dashed, both ends)
EDGES = [
    ((140, 400), (140, 250), 'โอนเงิน<br>ผ่าน QR', True, False),
    ((370, 135), (260, 135), 'ตรวจยอด<br>ด้วยตนเอง', True, False),
    ((260, 400), (370, 250), 'ซื้อ/ขอเปลี่ยน<br>รับใบเสร็จ', False, True),
    ((260, 515), (370, 515), 'เปิดใบเสร็จ<br>ผ่านลิงก์', False, False),
    ((490, 250), (490, 400), 'ใช้งานผ่าน<br>เบราว์เซอร์', False, False),
    ((720, 250), (610, 400), 'อนุมัติ ตั้งค่า<br>ดูรายงาน', False, False),
    ((840, 400), (840, 250), 'ส่งสินค้า ผลเคลม<br>ชำระเงิน ส่งเคลม', True, True),
]


def html(page, rect, body, cls=''):
    spare = page.insert_htmlbox(rect, f'<p class="{cls}">{body}</p>', css=CSS, archive=ARCH)
    if spare[0] < 0:
        raise SystemExit(f'text does not fit: {body[:30]}')
    return spare


def centered(page, x0, y0, x1, y1, body, cls=''):
    """Place html vertically centred inside the rect."""
    probe = pymupdf.open().new_page(width=W, height=H)
    spare, _ = probe.insert_htmlbox(pymupdf.Rect(x0, y0, x1, y1), f'<p class="{cls}">{body}</p>', css=CSS, archive=ARCH)
    used = (y1 - y0) - spare
    top = y0 + max(0, spare / 2)
    html(page, pymupdf.Rect(x0, top, x1, top + used + 2), body, cls)


def head(page, a, b):
    ang = math.atan2(b[1] - a[1], b[0] - a[0])
    k = 13
    pts = [b,
           (b[0] - k * math.cos(ang - .42), b[1] - k * math.sin(ang - .42)),
           (b[0] - k * math.cos(ang + .42), b[1] - k * math.sin(ang + .42))]
    page.draw_polyline(pts + [b], color=INK, fill=INK, closePath=True, width=1)


def main():
    doc = pymupdf.open()
    page = doc.new_page(width=W, height=H)
    page.draw_rect(page.rect, color=None, fill=WHITE)
    for name, (x, y, w, h, fill, dashed, thick, body) in BOXES.items():
        page.draw_rect(pymupdf.Rect(x, y, x + w, y + h), color=INK, fill=fill, width=thick,
                       radius=0.08, dashes='[7 4] 0' if dashed else None)
        centered(page, x + 8, y + 6, x + w - 8, y + h - 6, body, 'sys' if name == 'system' else '')
    for a, b, label, dashed, both in EDGES:
        # stop the line short of the arrow tip so the head is crisp
        page.draw_line(a, b, color=INK, width=2, dashes='[7 4] 0' if dashed else None)
        head(page, a, b)
        if both:
            head(page, b, a)
        mx, my = (a[0] + b[0]) / 2, (a[1] + b[1]) / 2
        probe = pymupdf.open().new_page(width=W, height=H)
        r = pymupdf.Rect(mx - 70, my - 30, mx + 70, my + 30)
        spare, _ = probe.insert_htmlbox(r, f'<p class="t">{label}</p>', css=CSS, archive=ARCH)
        used = r.height - spare
        half = max(LABEL_FONT.text_length(t, fontsize=20) for t in label.split('<br>')) / 2 + 5
        bg = pymupdf.Rect(mx - half, my - used / 2 - 2, mx + half, my + used / 2 + 2)
        page.draw_rect(bg, color=None, fill=WHITE)
        html(page, pymupdf.Rect(mx - 70, my - used / 2, mx + 70, my + used / 2 + 2), label, 't')
    html(page, pymupdf.Rect(20, 650, 960, 700),
         'เส้นทึบ = ทำผ่าน F.T. พัฒนา Cloud RMS · เส้นประ = เกิดขึ้นนอกระบบ ไม่มีการเชื่อมต่อ', 't')
    pix = page.get_pixmap(dpi=220)
    pix.save(str(OUT))
    print('saved', OUT, pix.width, 'x', pix.height)


if __name__ == '__main__':
    main()
