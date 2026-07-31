# -*- coding: utf-8 -*-
"""
⑤ 검증 결과 HTML 리포트
------------------------
evaluate.py 가 만든 data/eval_report.json 을 사람이 눈으로 확인하는 형태로 바꾼다.
지표만으로는 "왜 그 점수인지"가 안 보이므로 Top-K 결과를 썸네일로 같이 깐다.

썸네일은 base64 로 파일 안에 박아 넣어 HTML 한 장만 열어도(또는 공유해도) 보인다.

출력물:
  docs/eval_report.html

사용 예)  (프로젝트 루트에서)
    python src/fashionclip/report.py
    python src/fashionclip/report.py --thumb 160     # 썸네일 크게
"""

import argparse
import base64
import html
import io
import json
import os
import sys

_HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(_HERE))  # src/
import config  # noqa: E402

config.utf8_stdout()

REPORT_JSON = os.path.join(config.DATA_DIR, "eval_report.json")
REPORT_HTML = os.path.join(config.ROOT, "docs", "eval_report.html")

_thumb_cache = {}


def thumb(pid, size: int = 128) -> str:
    """상품 이미지를 base64 data URI 로. 이미지가 없으면 빈 문자열."""
    key = (str(pid), size)
    if key in _thumb_cache:
        return _thumb_cache[key]
    path = os.path.join(config.IMAGES_DIR, f"{pid}.jpg")
    uri = ""
    if os.path.exists(path):
        try:
            from PIL import Image
            with Image.open(path) as im:
                im = im.convert("RGB")
                im.thumbnail((size, size), Image.LANCZOS)
                buf = io.BytesIO()
                im.save(buf, "JPEG", quality=72)
            uri = "data:image/jpeg;base64," + base64.b64encode(buf.getvalue()).decode()
        except Exception:  # noqa: BLE001
            uri = ""
    _thumb_cache[key] = uri
    return uri


def card_html(c: dict, size: int, ok: bool = None) -> str:
    """상품 카드 한 장. ok=True/False 면 테두리로 정답 여부를 표시."""
    cls = "card" + ("" if ok is None else (" hit" if ok else " miss"))
    src = thumb(c["id"], size)
    img = (f'<img src="{src}" alt="">' if src
           else '<div class="noimg">이미지 없음<br><span>images/ 미보유</span></div>')
    score = f'<span class="score">{c["score"]:.3f}</span>' if "score" in c else ""
    return (
        f'<div class="{cls}" style="width:{size}px">{img}{score}'
        f'<div class="meta"><b>{html.escape(str(c.get("category") or "-"))}</b>'
        f'<span>{html.escape(str(c.get("brand") or "-"))}</span>'
        f'<span class="t">{html.escape(str(c.get("title") or "")[:40])}</span></div></div>'
    )


def bar(value: float, ref: float = 1.0) -> str:
    pct = max(0.0, min(1.0, value / ref)) * 100
    return f'<div class="bar"><div style="width:{pct:.1f}%"></div></div>'


def build(report: dict, size: int) -> str:
    p = report["precision"]
    d = report["duplicates"]
    r = report.get("robustness")
    corpus = report["corpus"]
    pc, pb = p["precision_category"], p["precision_brand"]

    out = []
    A = out.append

    A(f"""<h1>FashionCLIP 유사검색 검증 리포트</h1>
<p class="sub">{html.escape(report["model"])} · 색인 {corpus["items"]:,}건 × {corpus["dim"]}차원
· 생성 {html.escape(report["generated_at"])}</p>""")

    # ---- 요약 ----
    lift = pc["P@1"] / p["baseline_category"] if p["baseline_category"] else 0
    r1 = f'{r["overall"]["recall@1"]:.1%}' if r else "미실행"
    A(f"""<section><h2>요약</h2><div class="cards">
<div class="kpi"><span>카테고리 P@1</span><b>{pc["P@1"]:.1%}</b>
  <em>랜덤 {p["baseline_category"]:.1%} 대비 {lift:.1f}배</em></div>
<div class="kpi"><span>카테고리 P@5</span><b>{pc["P@5"]:.1%}</b>
  <em>Top-5 중 같은 종류 비율</em></div>
<div class="kpi"><span>브랜드 P@5</span><b>{pb["P@5"]:.1%}</b>
  <em>랜덤 {p["baseline_brand"]:.1%}</em></div>
<div class="kpi"><span>변형 쿼리 Recall@1</span><b>{r1}</b>
  <em>압축·크롭·회전 후 원본 복원</em></div>
</div></section>""")

    # ---- 임계값 근거 ----
    s, t1 = p["score_separation"], p["top1_score"]
    A(f"""<section><h2>유사도 분포 — 임계값 근거</h2>
<p class="note">명세의 "유사도 임계값 미만 제외"를 정하려면 같은 종류 쌍과 다른 종류 쌍의
코사인이 어디서 갈리는지 알아야 한다. 다른 카테고리 쌍의 상위 1%가
<b>{s["diff_category"]["p99"]:.3f}</b>이므로, 그 위를 남기면 오답이 거의 섞이지 않는다.</p>
<table>
<tr><th>구분</th><th>평균</th><th>중앙값(p50)</th><th>p90</th><th>p99</th></tr>
<tr><td>같은 카테고리 쌍</td><td>{s["same_category"]["mean"]:.3f}</td>
    <td>{s["same_category"]["p50"]:.3f}</td><td>{s["same_category"]["p90"]:.3f}</td><td>-</td></tr>
<tr><td>다른 카테고리 쌍</td><td>{s["diff_category"]["mean"]:.3f}</td>
    <td>{s["diff_category"]["p50"]:.3f}</td><td>{s["diff_category"]["p90"]:.3f}</td>
    <td><b>{s["diff_category"]["p99"]:.3f}</b></td></tr>
<tr><td>실제 Top-1 점수</td><td>{t1["mean"]:.3f}</td><td>{t1["p50"]:.3f}</td>
    <td>{t1["p90"]:.3f}</td><td>p10 {t1["p10"]:.3f}</td></tr>
</table></section>""")

    # ---- 카테고리별 ----
    A('<section><h2>카테고리별 P@5</h2><table class="cat">')
    for cat, v in sorted(p["per_category_p5"].items(), key=lambda x: -x[1]):
        A(f'<tr><td>{html.escape(cat)}</td><td class="num">{v:.1%}</td>'
          f'<td class="barcell">{bar(v)}</td></tr>')
    A("</table></section>")

    # ---- 정성: Top-8 ----
    A(f"""<section><h2>카테고리별 검색 결과 (Top-8)</h2>
<p class="note">맨 왼쪽이 쿼리. <span class="lg hit"></span> 같은 카테고리,
<span class="lg miss"></span> 다른 카테고리.</p>""")
    for sc in p["showcase"]:
        q = sc["query"]
        A('<div class="row"><div class="qwrap">' + card_html(q, size) + "</div><div class=\"res\">")
        for c in sc["results"]:
            A(card_html(c, size, ok=(c.get("category") == q.get("category"))))
        A("</div></div>")
    A("</section>")

    # ---- 근접중복 ----
    A(f"""<section><h2>근접중복</h2>
<p class="note">코사인이 지나치게 높은 쌍 = 같은 상품이 여러 번 올라온 경우.
Top-K 자리를 잡아먹으므로 검색 시 걸러내는 편이 좋다.
비교한 쌍 {d["total_pairs_compared"]:,}개 중 —
{" · ".join(f"{k} {v}쌍" for k, v in d["thresholds"].items())}</p>""")
    for pair in d["top_pairs"]:
        A('<div class="pair"><span class="ps">%.4f</span>%s%s</div>'
          % (pair["score"], card_html(pair["a"], size), card_html(pair["b"], size)))
    A("</section>")

    # ---- 견고성 ----
    if r:
        A(f"""<section><h2>견고성 — 변형 쿼리로 원본 복원</h2>
<p class="note">표본 {r["sample_size"]}개에 변형을 준 뒤 재임베딩해 원본이 몇 위로 돌아오는지 측정
(총 {r["total_queries"]}회). 정답이 확실한 유일한 지표이고, 사용자가 찍은 사진으로 검색하는
상황과 그대로 대응한다.</p>
<table><tr><th>변형</th><th>Recall@1</th><th>Recall@5</th><th>중앙 순위</th>
<th>원본과 코사인</th><th></th></tr>""")
        for name, v in r["per_augmentation"].items():
            A(f'<tr><td>{html.escape(name)}</td><td class="num">{v["recall@1"]:.1%}</td>'
              f'<td class="num">{v["recall@5"]:.1%}</td>'
              f'<td class="num">{v["median_rank"]}</td>'
              f'<td class="num">{v["cosine_to_original"]:.3f}</td>'
              f'<td class="barcell">{bar(v["recall@1"])}</td></tr>')
        A(f'<tr class="tot"><td>전체</td><td class="num">{r["overall"]["recall@1"]:.1%}</td>'
          f'<td class="num">{r["overall"]["recall@5"]:.1%}</td>'
          f'<td class="num">{r["overall"]["median_rank"]}</td><td>-</td>'
          f'<td class="barcell">{bar(r["overall"]["recall@1"])}</td></tr>')
        A("</table>")

        if r["failures"]:
            A('<h3>복원 실패 사례</h3><p class="note">변형 후 원본이 1위로 돌아오지 않은 경우. '
              '왼쪽이 원본, 오른쪽이 대신 1위가 된 상품.</p>')
            for f in r["failures"]:
                A('<div class="pair"><span class="ps">%s<br><small>원본 %d위</small></span>%s%s</div>'
                  % (html.escape(f["augmentation"]), f["rank_of_original"],
                     card_html(f["original"], size), card_html(f["top1_instead"], size)))
        A("</section>")

    return "\n".join(out)


CSS = """
:root{--bg:#fff;--fg:#16181d;--mut:#6b7280;--line:#e5e7eb;--acc:#2563eb;
      --hit:#16a34a;--miss:#d1d5db;--card:#f9fafb}
@media (prefers-color-scheme:dark){
  :root{--bg:#111317;--fg:#e8eaed;--mut:#9aa0a6;--line:#2a2e35;--acc:#60a5fa;
        --hit:#34d399;--miss:#3a3f47;--card:#1a1d22}}
*{box-sizing:border-box}
body{margin:0;padding:32px 28px 80px;background:var(--bg);color:var(--fg);
     font:15px/1.6 -apple-system,"Segoe UI",Roboto,"Malgun Gothic",sans-serif}
h1{font-size:26px;margin:0 0 4px}h2{font-size:19px;margin:0 0 12px}
h3{font-size:16px;margin:24px 0 8px}
.sub{color:var(--mut);margin:0 0 28px;font-size:13px}
section{margin:0 0 40px;padding:20px;border:1px solid var(--line);border-radius:12px}
.note{color:var(--mut);font-size:13px;margin:0 0 16px}
.cards{display:flex;gap:12px;flex-wrap:wrap}
.kpi{flex:1 1 180px;background:var(--card);border-radius:10px;padding:14px 16px}
.kpi span{display:block;font-size:12px;color:var(--mut)}
.kpi b{display:block;font-size:27px;line-height:1.25;color:var(--acc)}
.kpi em{font-size:11px;color:var(--mut);font-style:normal}
table{border-collapse:collapse;width:100%;font-size:13px}
th,td{text-align:left;padding:7px 10px;border-bottom:1px solid var(--line)}
th{color:var(--mut);font-weight:600}
td.num{text-align:right;font-variant-numeric:tabular-nums;white-space:nowrap}
tr.tot td{font-weight:700;border-top:2px solid var(--line)}
table.cat td:first-child{width:90px}
.barcell{width:45%}
.bar{background:var(--card);border-radius:4px;height:8px;overflow:hidden}
.bar>div{background:var(--acc);height:100%}
.row{display:flex;gap:16px;align-items:flex-start;padding:14px 0;
     border-bottom:1px solid var(--line);overflow-x:auto}
.qwrap{padding-right:16px;border-right:2px solid var(--line);flex:none}
.res{display:flex;gap:8px;flex:none}
.card{flex:none;background:var(--card);border-radius:8px;padding:5px;
      border:2px solid transparent;position:relative}
.card.hit{border-color:var(--hit)}.card.miss{border-color:var(--miss)}
.card img{width:100%;border-radius:5px;display:block}
.noimg{aspect-ratio:1;display:flex;flex-direction:column;align-items:center;
       justify-content:center;color:var(--mut);font-size:11px;text-align:center}
.noimg span{font-size:9px}
.score{position:absolute;top:8px;right:8px;background:rgba(0,0,0,.72);color:#fff;
       font-size:10px;padding:1px 5px;border-radius:4px;font-variant-numeric:tabular-nums}
.meta{font-size:10px;line-height:1.4;padding:4px 2px 2px;overflow:hidden}
.meta b{display:block}.meta span{display:block;color:var(--mut)}
.meta .t{white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.pair{display:flex;gap:10px;align-items:center;padding:10px 0;
      border-bottom:1px solid var(--line)}
.ps{width:74px;flex:none;font-size:13px;font-weight:700;
    font-variant-numeric:tabular-nums;color:var(--acc)}
.ps small{font-weight:400;color:var(--mut)}
.lg{display:inline-block;width:10px;height:10px;border-radius:3px;border:2px solid}
.lg.hit{border-color:var(--hit)}.lg.miss{border-color:var(--miss)}
"""


def main():
    ap = argparse.ArgumentParser(description="검증 결과 HTML 리포트 생성")
    ap.add_argument("--in", dest="infile", default=REPORT_JSON)
    ap.add_argument("--out", default=REPORT_HTML)
    ap.add_argument("--thumb", type=int, default=128, help="썸네일 한 변(px)")
    args = ap.parse_args()

    if not os.path.exists(args.infile):
        raise SystemExit(f"{args.infile} 이 없습니다. 먼저 evaluate.py 를 실행하세요.")
    with open(args.infile, encoding="utf-8") as f:
        report = json.load(f)

    body = build(report, args.thumb)
    doc = (f'<!doctype html><html lang="ko"><head><meta charset="utf-8">'
           f'<meta name="viewport" content="width=device-width,initial-scale=1">'
           f'<title>FashionCLIP 유사검색 검증 리포트</title><style>{CSS}</style></head>'
           f"<body>{body}</body></html>")

    os.makedirs(os.path.dirname(args.out), exist_ok=True)
    with open(args.out, "w", encoding="utf-8") as f:
        f.write(doc)

    missing = sum(1 for v in _thumb_cache.values() if not v)
    size_mb = os.path.getsize(args.out) / 1024 / 1024
    if missing:
        print(f"  ! 썸네일 {missing}개 누락(images/ 에 파일 없음)")
    print(f"✔ 리포트 → {args.out}  ({size_mb:.1f}MB, 썸네일 {len(_thumb_cache)}장 포함)")


if __name__ == "__main__":
    main()
