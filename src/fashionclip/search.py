# -*- coding: utf-8 -*-
"""
② 유사 상품 검색/추천
----------------------
임베딩 코사인 유사도로 특정 상품과 비슷한 상품 Top-K를 찾는다.

사용 예)  (프로젝트 루트에서)
    python src/fashionclip/search.py --id 9158860
    python src/fashionclip/search.py --idx 0 --topk 10
    python src/fashionclip/search.py --id 9158860 --same-category
"""

import argparse
import json
import os
import sys

import numpy as np

_HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(_HERE))  # src/
import config  # noqa: E402

config.utf8_stdout()


def main():
    parser = argparse.ArgumentParser(description="FashionCLIP 유사 상품 검색")
    parser.add_argument("--emb", default=config.EMB_NPY)
    parser.add_argument("--index", dest="index_file", default=config.INDEX_JSON)
    parser.add_argument("--id", dest="pid", default=None, help="기준 상품 id")
    parser.add_argument("--idx", type=int, default=None, help="기준 embed_index")
    parser.add_argument("--topk", type=int, default=8)
    parser.add_argument("--same-category", action="store_true")
    args = parser.parse_args()

    embeddings = np.load(args.emb)  # (N,512) 정규화됨
    with open(args.index_file, encoding="utf-8") as f:
        index = json.load(f)

    if args.pid is not None:
        matches = [i for i, it in enumerate(index) if str(it["id"]) == str(args.pid)]
        if not matches:
            print(f"id={args.pid} 를 인덱스에서 찾지 못함", file=sys.stderr)
            sys.exit(1)
        base = matches[0]
    elif args.idx is not None:
        base = args.idx
    else:
        base = 0

    query = embeddings[base]
    sims = embeddings @ query
    b = index[base]

    print("=" * 60)
    print(f"[기준] {b['title']}")
    print(f"       {b['brand']} | {b['category']} | {b['price']:,}원")
    print(f"       {b['url']}")
    print("=" * 60)
    print(f"[비슷한 상품 Top {args.topk}]\n")

    shown = 0
    for i in np.argsort(-sims):
        if i == base:
            continue
        it = index[i]
        if args.same_category and it["category"] != b["category"]:
            continue
        price = it["price"]
        price_s = f"{price:,}원" if isinstance(price, (int, float)) else str(price)
        print(f"  {shown + 1:>2}. [{sims[i]:.3f}] {it['title']}")
        print(f"       {it['brand']} | {it['category']} | {price_s}")
        print(f"       {it['url']}\n")
        shown += 1
        if shown >= args.topk:
            break


if __name__ == "__main__":
    main()
