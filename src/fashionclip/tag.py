# -*- coding: utf-8 -*-
"""
③ 자동 태깅 / 제로샷 분류
--------------------------
이미지 임베딩과 '텍스트 라벨 임베딩'의 유사도로
색상 / 아이템 / 패턴 / 스타일 태그를 라벨 없이 자동 부여.

- FashionCLIP은 영어 학습 모델 → 라벨은 영어, 결과에 한글 병기.

출력물:
  data/fashionclip_tags.json / .csv

사용 예)  python src/fashionclip/tag.py
"""

import argparse
import csv
import json
import os
import sys

import numpy as np

_HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(_HERE))  # src/
sys.path.insert(0, _HERE)                   # src/fashionclip/
import config          # noqa: E402
import common          # noqa: E402

# 라벨 그룹: (영어, 한글)
LABEL_GROUPS = {
    "item": [
        ("t-shirt", "티셔츠"), ("shirt", "셔츠"), ("sweater", "스웨터"),
        ("hoodie", "후드티"), ("jacket", "자켓"), ("coat", "코트"),
        ("pants", "바지"), ("jeans", "청바지"), ("shorts", "반바지"),
        ("skirt", "치마"), ("dress", "원피스"), ("sneakers", "스니커즈"),
        ("boots", "부츠"), ("bag", "가방"), ("hat", "모자"),
        ("sunglasses", "선글라스"), ("watch", "시계"), ("jewelry", "주얼리"),
    ],
    "color": [
        ("black", "블랙"), ("white", "화이트"), ("gray", "그레이"),
        ("beige", "베이지"), ("brown", "브라운"), ("navy", "네이비"),
        ("blue", "블루"), ("green", "그린"), ("red", "레드"),
        ("pink", "핑크"), ("purple", "퍼플"), ("yellow", "옐로우"),
        ("orange", "오렌지"), ("multicolor", "멀티컬러"),
    ],
    "pattern": [
        ("solid color", "무지"), ("striped", "스트라이프"), ("checked", "체크"),
        ("floral", "플로럴"), ("graphic print", "그래픽 프린트"),
        ("camouflage", "카모"), ("logo print", "로고"),
    ],
    "style": [
        ("casual", "캐주얼"), ("streetwear", "스트릿"), ("vintage", "빈티지"),
        ("formal", "포멀"), ("sporty", "스포티"), ("minimal", "미니멀"),
        ("workwear", "워크웨어"), ("gorpcore outdoor", "고프코어"),
    ],
}
PROMPT = "a photo of a {} fashion item"


def main():
    parser = argparse.ArgumentParser(description="FashionCLIP 자동 태깅")
    parser.add_argument("--emb", default=config.EMB_NPY)
    parser.add_argument("--index", dest="index_file", default=config.INDEX_JSON)
    parser.add_argument("--json-out", default=config.TAGS_JSON)
    parser.add_argument("--csv-out", default=config.TAGS_CSV)
    parser.add_argument("--device", default=None)
    args = parser.parse_args()

    embeddings = np.load(args.emb)
    with open(args.index_file, encoding="utf-8") as f:
        index = json.load(f)

    print("■ 라벨 텍스트 임베딩 생성")
    group_vecs, group_labels = {}, {}
    for group, labels in LABEL_GROUPS.items():
        prompts = [PROMPT.format(en) for en, _ko in labels]
        group_vecs[group] = common.embed_texts(prompts, device=args.device)
        group_labels[group] = labels

    print("■ 상품 태깅 중")
    results = []
    for i, item in enumerate(index):
        img_vec = embeddings[i]
        tags, scores = {}, {}
        for group, vecs in group_vecs.items():
            sims = vecs @ img_vec
            best = int(np.argmax(sims))
            en, ko = group_labels[group][best]
            tags[group], tags[group + "_en"] = ko, en
            scores[group] = round(float(sims[best]), 3)
        results.append({
            "id": item["id"], "title": item.get("title"),
            "category": item.get("category"), "url": item.get("url"),
            "tag_item": tags["item"], "tag_color": tags["color"],
            "tag_pattern": tags["pattern"], "tag_style": tags["style"],
            "tag_item_en": tags["item_en"], "tag_color_en": tags["color_en"],
            "tag_pattern_en": tags["pattern_en"], "tag_style_en": tags["style_en"],
            "scores": scores,
        })
        if (i + 1) % 100 == 0:
            print(f"    {i + 1}/{len(index)}")

    with open(args.json_out, "w", encoding="utf-8") as f:
        json.dump(results, f, ensure_ascii=False, indent=2)

    cols = ["id", "title", "category", "tag_item", "tag_color",
            "tag_pattern", "tag_style", "url"]
    with open(args.csv_out, "w", encoding="utf-8-sig", newline="") as f:
        w = csv.DictWriter(f, fieldnames=cols, extrasaction="ignore")
        w.writeheader()
        for r in results:
            w.writerow(r)

    print(f"\n✔ 태그 {len(results)}개 → {args.json_out}, {args.csv_out}")
    for r in results[:3]:
        print(f"  · {r['title']}  →  "
              f"{r['tag_color']}/{r['tag_item']}/{r['tag_pattern']}/{r['tag_style']}")


if __name__ == "__main__":
    main()
