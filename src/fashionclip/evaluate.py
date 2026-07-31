# -*- coding: utf-8 -*-
"""
④ 유사검색 성능 검증
--------------------
색인된 임베딩이 "실제로 비슷한 걸 찾아오는지"를 수치로 검증한다.
search.py 는 Top-K 를 뽑기만 할 뿐 그게 맞는지 재지 않으므로, 그 공백을 메운다.

세 가지를 잰다.

  A. 검색 정확도 (Precision@K)
     카테고리/브랜드 라벨을 정답 프록시로 써서 Top-K 중 같은 라벨 비율을 센다.
     라벨이 균등(12종×120개)이라 랜덤 기준선이 명확해 비교가 쉽다.
     같은/다른 카테고리 쌍의 코사인 분포도 함께 뽑아 임계값 근거로 쓴다.

  B. 근접중복 (near-duplicate)
     코사인이 지나치게 높은 쌍 = 같은 상품 중복 등록. Top-K 를 잡아먹어
     검색 품질을 갉아먹으므로 얼마나 있는지 확인한다.

  C. 견고성 (자기복원 Recall@1)
     쿼리 이미지를 압축·리사이즈·크롭·회전 등으로 변형한 뒤 재임베딩해서
     원본이 Top-1 으로 돌아오는지 본다. 정답이 100%% 확실한 유일한 지표이고,
     "사용자가 찍은 사진으로 검색"(SRCH-01) 시나리오와 그대로 대응한다.
     이 단계만 torch 재임베딩이 필요하다(--skip-robust 로 생략 가능).

출력물:
  data/eval_report.json   지표 + 리포트용 원자료(Top-K, 중복쌍, 실패사례)

사용 예)  (프로젝트 루트에서)
    python src/fashionclip/evaluate.py
    python src/fashionclip/evaluate.py --skip-robust     # A,B 만 (수초)
    python src/fashionclip/evaluate.py --sample 300      # 견고성 표본 늘리기
"""

import argparse
import io
import json
import os
import sys
import time

import numpy as np

_HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(_HERE))  # src/
sys.path.insert(0, _HERE)                   # src/fashionclip/
import config  # noqa: E402

config.utf8_stdout()

REPORT_JSON = os.path.join(config.DATA_DIR, "eval_report.json")

# Top-K 지표를 계산할 K 값
KS = (1, 5, 10)

# 근접중복으로 볼 코사인 임계값
DUP_THRESHOLDS = (0.99, 0.98, 0.95)


# ----------------------------------------------------------------------
# 공통
# ----------------------------------------------------------------------
def load_index(emb_path: str, index_path: str):
    embeddings = np.load(emb_path)
    with open(index_path, encoding="utf-8") as f:
        index = json.load(f)
    if len(index) != embeddings.shape[0]:
        raise SystemExit(
            f"인덱스({len(index)})와 임베딩({embeddings.shape[0]}) 개수가 다릅니다. "
            "embed.py 를 다시 실행하세요."
        )
    norms = np.linalg.norm(embeddings, axis=1)
    if not np.allclose(norms, 1.0, atol=1e-3):
        print(f"  ! 경고: L2 정규화가 안 된 벡터가 있습니다 "
              f"(norm {norms.min():.3f}~{norms.max():.3f}) → 정규화 후 진행")
        embeddings = embeddings / norms[:, None]
    return embeddings.astype("float32"), index


def image_path_for(item: dict) -> str:
    """인덱스 항목의 이미지 경로. index.json 의 image_path 는 색인 당시의
    절대경로라 다른 PC 에서 깨지므로, id 기준으로 먼저 찾는다."""
    p = os.path.join(config.IMAGES_DIR, f"{item['id']}.jpg")
    if os.path.exists(p):
        return p
    return item.get("image_path") or p


def _card(item: dict, score: float = None) -> dict:
    c = {"id": item["id"], "title": item.get("title"), "brand": item.get("brand"),
         "category": item.get("category")}
    if score is not None:
        c["score"] = round(float(score), 4)
    return c


# ----------------------------------------------------------------------
# A. 검색 정확도
# ----------------------------------------------------------------------
def eval_precision(embeddings, index, ks=KS, sample_per_category=1):
    """Top-K 중 같은 카테고리/브랜드 비율. 전 상품을 한 번씩 쿼리로 쓴다."""
    n = embeddings.shape[0]
    cats = np.array([it.get("category") or "" for it in index])
    brands = np.array([it.get("brand") or "" for it in index])
    maxk = max(ks)

    hits_cat = {k: 0 for k in ks}
    hits_brand = {k: 0 for k in ks}
    per_cat_hits, per_cat_n = {}, {}
    top1_scores = []
    # 카테고리별 대표 쿼리의 Top-K (정성 리포트용)
    showcase, seen_cat = [], {}

    # 같은/다른 카테고리 쌍의 코사인 분포 표본 (임계값 근거)
    rng = np.random.default_rng(42)
    same_scores, diff_scores = [], []

    # 메모리 절약을 위해 행 블록 단위로 계산
    block = 256
    for start in range(0, n, block):
        stop = min(start + block, n)
        sims = embeddings[start:stop] @ embeddings.T          # (b, n)
        rows = np.arange(start, stop)
        sims[np.arange(stop - start), rows] = -np.inf          # 자기 자신 제외

        top = np.argpartition(-sims, maxk, axis=1)[:, :maxk]
        # argpartition 은 순서를 보장하지 않으므로 재정렬
        ordered = np.take_along_axis(
            top, np.argsort(-np.take_along_axis(sims, top, axis=1), axis=1), axis=1)

        for r, gi in enumerate(rows):
            cat, brand = cats[gi], brands[gi]
            neigh = ordered[r]
            top1_scores.append(float(sims[r, neigh[0]]))
            per_cat_n[cat] = per_cat_n.get(cat, 0) + 1
            for k in ks:
                ck = int((cats[neigh[:k]] == cat).sum())
                hits_cat[k] += ck
                hits_brand[k] += int((brands[neigh[:k]] == brand).sum())
                if k == 5:
                    per_cat_hits[cat] = per_cat_hits.get(cat, 0) + ck

            if seen_cat.get(cat, 0) < sample_per_category:
                seen_cat[cat] = seen_cat.get(cat, 0) + 1
                showcase.append({
                    "query": _card(index[gi]),
                    "results": [_card(index[int(j)], sims[r, j]) for j in neigh[:8]],
                })

        # 코사인 분포 표본 (블록마다 일부 열만 뽑아 누적)
        pick = rng.choice(n, size=min(200, n), replace=False)
        sub = sims[:, pick]
        same_mask = cats[rows][:, None] == cats[pick][None, :]
        finite = np.isfinite(sub)
        same_scores.append(sub[same_mask & finite])
        diff_scores.append(sub[(~same_mask) & finite])

    same = np.concatenate(same_scores)
    diff = np.concatenate(diff_scores)

    # 라벨이 균등하지 않을 수 있으므로 실제 분포로 랜덤 기준선 계산
    _, counts = np.unique(cats, return_counts=True)
    baseline_cat = float(((counts * (counts - 1)).sum()) / (n * (n - 1)))
    _, bcounts = np.unique(brands, return_counts=True)
    baseline_brand = float(((bcounts * (bcounts - 1)).sum()) / (n * (n - 1)))

    def pct(a, q):
        return round(float(np.percentile(a, q)), 4)

    return {
        "n_queries": n,
        "precision_category": {f"P@{k}": round(hits_cat[k] / (n * k), 4) for k in ks},
        "precision_brand": {f"P@{k}": round(hits_brand[k] / (n * k), 4) for k in ks},
        "baseline_category": round(baseline_cat, 4),
        "baseline_brand": round(baseline_brand, 4),
        "per_category_p5": {
            c: round(per_cat_hits.get(c, 0) / (per_cat_n[c] * 5), 4)
            for c in sorted(per_cat_n)
        },
        "top1_score": {
            "mean": round(float(np.mean(top1_scores)), 4),
            "p10": pct(top1_scores, 10), "p50": pct(top1_scores, 50),
            "p90": pct(top1_scores, 90),
        },
        "score_separation": {
            "same_category": {"mean": round(float(same.mean()), 4),
                              "p50": pct(same, 50), "p90": pct(same, 90)},
            "diff_category": {"mean": round(float(diff.mean()), 4),
                              "p50": pct(diff, 50), "p90": pct(diff, 90),
                              "p99": pct(diff, 99)},
        },
        "showcase": showcase,
    }


# ----------------------------------------------------------------------
# B. 근접중복
# ----------------------------------------------------------------------
def eval_duplicates(embeddings, index, thresholds=DUP_THRESHOLDS, top_pairs=24):
    """코사인이 임계값을 넘는 쌍을 센다. 같은 상품이 여러 번 올라온 경우를 잡는다."""
    n = embeddings.shape[0]
    lowest = min(thresholds)
    counts = {f"cos>{t}": 0 for t in thresholds}
    pairs = []

    block = 256
    for start in range(0, n, block):
        stop = min(start + block, n)
        sims = embeddings[start:stop] @ embeddings.T
        # 상삼각만 보기 위해 j <= i 를 마스킹 (쌍 중복 방지)
        rows = np.arange(start, stop)
        col = np.arange(n)[None, :]
        sims[col <= rows[:, None]] = -np.inf

        for t in thresholds:
            counts[f"cos>{t}"] += int((sims > t).sum())

        ri, ci = np.where(sims > lowest)
        for r, c in zip(ri, ci):
            pairs.append((float(sims[r, c]), int(rows[r]), int(c)))

    pairs.sort(reverse=True)
    return {
        "thresholds": counts,
        "total_pairs_compared": n * (n - 1) // 2,
        "top_pairs": [
            {"score": round(s, 4), "a": _card(index[i]), "b": _card(index[j])}
            for s, i, j in pairs[:top_pairs]
        ],
    }


# ----------------------------------------------------------------------
# C. 견고성 (자기복원)
# ----------------------------------------------------------------------
def _augment(img):
    """검색 쿼리에서 실제로 일어나는 변형들. (이름, 변형이미지) 목록 반환."""
    from PIL import Image, ImageEnhance

    w, h = img.size
    out = []

    # 재압축 — 사용자가 캡처/공유한 이미지
    buf = io.BytesIO()
    img.save(buf, "JPEG", quality=30)
    buf.seek(0)
    out.append(("jpeg_q30", Image.open(buf).convert("RGB")))

    # 저해상도 — 썸네일만 가진 경우
    small = img.resize((max(1, w // 4), max(1, h // 4)), Image.BICUBIC)
    out.append(("resize_25%", small.resize((w, h), Image.BICUBIC)))

    # 밝기 — 조명이 다른 환경에서 촬영
    out.append(("bright_1.4", ImageEnhance.Brightness(img).enhance(1.4)))
    out.append(("dark_0.6", ImageEnhance.Brightness(img).enhance(0.6)))

    # 중앙 크롭 — 프레임을 다르게 잡아 찍은 경우
    m = 0.075
    out.append(("crop_85%", img.crop((int(w * m), int(h * m),
                                      int(w * (1 - m)), int(h * (1 - m))))))

    # 좌우반전 / 기울기
    out.append(("hflip", img.transpose(Image.FLIP_LEFT_RIGHT)))
    out.append(("rotate_8", img.rotate(8, resample=Image.BICUBIC,
                                       fillcolor=(255, 255, 255))))
    return out


def eval_robustness(embeddings, index, sample=150, batch_size=32, device=None, seed=42):
    """변형된 쿼리로 원본을 다시 찾아오는지 검증. 정답이 확실한 유일한 지표."""
    from PIL import Image
    import common  # noqa: PLC0415 — torch 로딩을 이 단계에서만 하기 위해 지연 import

    rng = np.random.default_rng(seed)
    n = embeddings.shape[0]
    cand = [i for i in range(n) if os.path.exists(image_path_for(index[i]))]
    if not cand:
        raise SystemExit(
            f"이미지가 없습니다: {config.IMAGES_DIR}\n"
            "  images/ 는 .gitignore 대상이라 클론 직후엔 비어 있습니다. "
            "embed.py 를 실행해 내려받으세요."
        )
    picked = sorted(rng.choice(cand, size=min(sample, len(cand)), replace=False).tolist())
    if len(cand) < n:
        print(f"  이미지 없는 항목 {n - len(cand)}개는 표본에서 제외")

    # 변형본을 한꺼번에 만들어 배치로 임베딩
    names, origins, imgs = [], [], []
    for i in picked:
        with Image.open(image_path_for(index[i])) as im:
            im = im.convert("RGB")
            for name, aug in _augment(im):
                names.append(name)
                origins.append(i)
                imgs.append(aug)

    print(f"  표본 {len(picked)}개 × 변형 {len(imgs) // len(picked)}종 = {len(imgs)}장 재임베딩")
    q = common.embed_pil(imgs, batch_size=batch_size, device=device, progress=True)

    sims = q @ embeddings.T                       # (M, n)
    origins = np.array(origins)
    true_scores = sims[np.arange(len(origins)), origins]
    # 원본보다 점수가 높은 항목 수 = 원본의 0-based 순위
    ranks = (sims > true_scores[:, None]).sum(axis=1)

    per_aug, failures = {}, []
    for name in dict.fromkeys(names):
        m = np.array([x == name for x in names])
        r = ranks[m]
        per_aug[name] = {
            "recall@1": round(float((r == 0).mean()), 4),
            "recall@5": round(float((r < 5).mean()), 4),
            "median_rank": int(np.median(r)) + 1,
            "cosine_to_original": round(float(true_scores[m].mean()), 4),
        }

    for pos in np.argsort(-ranks)[:12]:
        if ranks[pos] == 0:
            break
        oi = int(origins[pos])
        best = int(np.argmax(sims[pos]))
        failures.append({
            "augmentation": names[pos],
            "rank_of_original": int(ranks[pos]) + 1,
            "original": _card(index[oi], true_scores[pos]),
            "top1_instead": _card(index[best], sims[pos, best]),
        })

    return {
        "sample_size": len(picked),
        "total_queries": len(imgs),
        "overall": {
            "recall@1": round(float((ranks == 0).mean()), 4),
            "recall@5": round(float((ranks < 5).mean()), 4),
            "median_rank": int(np.median(ranks)) + 1,
        },
        "per_augmentation": per_aug,
        "failures": failures,
    }


# ----------------------------------------------------------------------
def main():
    ap = argparse.ArgumentParser(description="FashionCLIP 유사검색 성능 검증")
    ap.add_argument("--emb", default=config.EMB_NPY)
    ap.add_argument("--index", dest="index_file", default=config.INDEX_JSON)
    ap.add_argument("--out", default=REPORT_JSON)
    ap.add_argument("--sample", type=int, default=150, help="견고성 검증 표본 수")
    ap.add_argument("--batch-size", type=int, default=32)
    ap.add_argument("--device", default=None)
    ap.add_argument("--skip-robust", action="store_true",
                    help="견고성 검증 생략(torch 재임베딩 없이 수초 내 완료)")
    args = ap.parse_args()

    t0 = time.time()
    embeddings, index = load_index(args.emb, args.index_file)
    print(f"■ 색인 로드: {embeddings.shape[0]}건 × {embeddings.shape[1]}차원\n")

    print("■ A. 검색 정확도 (Precision@K)")
    precision = eval_precision(embeddings, index)
    pc = precision["precision_category"]
    print(f"  카테고리 P@1 {pc['P@1']:.1%} / P@5 {pc['P@5']:.1%} / P@10 {pc['P@10']:.1%}"
          f"  (랜덤 기준선 {precision['baseline_category']:.1%})")
    print(f"  브랜드   P@5 {precision['precision_brand']['P@5']:.1%}"
          f"  (랜덤 기준선 {precision['baseline_brand']:.1%})\n")

    print("■ B. 근접중복")
    dups = eval_duplicates(embeddings, index)
    for k, v in dups["thresholds"].items():
        print(f"  {k}: {v}쌍")
    print()

    robustness = None
    if args.skip_robust:
        print("■ C. 견고성 — 생략(--skip-robust)\n")
    else:
        print("■ C. 견고성 (변형 쿼리로 원본 복원)")
        robustness = eval_robustness(embeddings, index, sample=args.sample,
                                     batch_size=args.batch_size, device=args.device)
        o = robustness["overall"]
        print(f"  전체 Recall@1 {o['recall@1']:.1%} / Recall@5 {o['recall@5']:.1%}")
        for name, v in robustness["per_augmentation"].items():
            print(f"    {name:<12} R@1 {v['recall@1']:.1%}  cos {v['cosine_to_original']:.3f}")
        print()

    report = {
        "generated_at": time.strftime("%Y-%m-%dT%H:%M:%S"),
        "model": "patrickjohncyh/fashion-clip",
        "corpus": {"items": embeddings.shape[0], "dim": int(embeddings.shape[1])},
        "precision": precision,
        "duplicates": dups,
        "robustness": robustness,
        "elapsed_sec": round(time.time() - t0, 1),
    }
    with open(args.out, "w", encoding="utf-8") as f:
        json.dump(report, f, ensure_ascii=False, indent=2)
    print(f"✔ 리포트 → {args.out}  ({report['elapsed_sec']}초)")
    print("  HTML 리포트: python src/fashionclip/report.py")


if __name__ == "__main__":
    main()
