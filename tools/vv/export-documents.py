"""Export repository V&V drafts; requires python-docx and the Codex DOCX renderer."""
import argparse
from pathlib import Path
import re
import shutil
import subprocess
import sys
from datetime import date

from docx import Document
from docx.shared import Inches, Pt, RGBColor
from docx.oxml import OxmlElement
from docx.oxml.ns import qn

ROOT = Path(__file__).resolve().parents[2]


def build(source, target, slides=False, export_date='2026-11-26', status='DRAFT'):
    document = Document()
    section = document.sections[0]
    if slides:
        section.page_width, section.page_height = Inches(12), Inches(6.75)
    section.top_margin = section.bottom_margin = Inches(0.7)
    section.left_margin = section.right_margin = Inches(0.8)
    for style_name in ['Normal', 'Title', 'Heading 1', 'Heading 2', 'List Bullet']:
        style = document.styles[style_name]
        style.font.name = 'Leelawadee UI'
        style.font.size = Pt(20 if slides else 11)
        fonts = style.element.get_or_add_rPr().get_or_add_rFonts()
        for script in ['ascii', 'hAnsi', 'eastAsia', 'cs']:
            fonts.set(qn('w:' + script), 'Leelawadee UI')
    document.styles['Title'].font.size = Pt(30 if slides else 23)
    document.styles['Title'].font.color.rgb = RGBColor(0, 0, 0)
    for border in document.styles.element.xpath('.//w:pBdr'):
        border.getparent().remove(border)
    document.styles['Heading 1'].font.size = Pt(26 if slides else 16)
    document.styles['Heading 1'].paragraph_format.space_before = Pt(10)
    # Word keeps a separate size for Thai and other complex scripts.
    for style_name in ['Normal', 'Title', 'Heading 1', 'Heading 2', 'List Bullet']:
        style = document.styles[style_name]
        properties = style.element.get_or_add_rPr()
        size = properties.find(qn('w:szCs'))
        if size is None:
            size = OxmlElement('w:szCs')
            properties.append(size)
        size.set(qn('w:val'), str(round(style.font.size.pt * 2)))
    normal = document.styles['Normal'].paragraph_format
    normal.space_after = Pt(6)
    normal.line_spacing = 1.2
    pending = []

    def flush():
        if pending:
            document.add_paragraph(' '.join(pending))
            pending.clear()

    for raw in source.read_text(encoding='utf-8').splitlines():
        line = raw.strip().replace('`', '')
        if not line:
            flush()
            continue
        if line.startswith('# '):
            flush()
            document.add_paragraph(line[2:], 'Title')
        elif line.startswith('## '):
            flush()
            if slides:
                document.add_page_break()
            document.add_paragraph(line[3:], 'Heading 1')
        elif line.startswith('- '):
            flush()
            document.add_paragraph(line[2:], 'List Bullet')
        elif re.match(r'^\d+\. ', line):
            flush()
            document.add_paragraph(line)
        elif slides:
            flush()
            document.add_paragraph(line)
        else:
            pending.append(line)
    flush()
    footer = section.footer.paragraphs[0]
    footer.text = f'F.T. Phatthana | {status} | {export_date} | '
    field = OxmlElement('w:fldSimple')
    field.set(qn('w:instr'), 'PAGE')
    footer._p.append(field)
    document.save(target)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--renderer', required=True, type=Path)
    parser.add_argument('--only', nargs='+', choices=['SRS-T02', 'SDD-T02', 'slides'])
    parser.add_argument('--date', default='2026-11-26', type=lambda value: date.fromisoformat(value).isoformat())
    parser.add_argument('--status', choices=['DRAFT', 'REVIEW'], default='DRAFT')
    args = parser.parse_args()
    qa = ROOT / '.review/vv'
    qa.mkdir(parents=True, exist_ok=True)
    specs = [
        ('docs/srs/SRS-T02.md', 'docs/srs/SRS-T02.docx', 'docs/srs/SRS-T02.pdf', False),
        ('docs/design/SDD-T02.md', 'docs/design/SDD-T02.docx', 'docs/design/SDD-T02.pdf', False),
        ('docs/vv/showcase/slides.md', '.review/vv/slides.docx', 'docs/vv/showcase/slides.pdf', True),
    ]
    for source, word, pdf, slides in specs:
        if args.only and Path(source).stem not in args.only:
            continue
        source, word, pdf = (ROOT / name for name in (source, word, pdf))
        build(source, word, slides, args.date, args.status)
        output = qa / source.stem
        subprocess.run([sys.executable, str(args.renderer), str(word), '--output_dir',
                        str(output), '--emit_pdf'], check=True)
        shutil.copyfile(output / (word.stem + '.pdf'), pdf)
        print(f'Exported {pdf.relative_to(ROOT)}', flush=True)


if __name__ == '__main__':
    main()
