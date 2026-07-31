# -*- coding: utf-8 -*-
"""
① 이미지 임베딩 생성
---------------------
상품 대표 이미지를 다운로드하고 FashionCLIP 임베딩(512차원)을 저장.

출력물:
  images/<id>.jpg                 상품 이미지 (캐시)
  data/fashionclip_embeddings.npy (N,512) float32, L2 정규화
  data/fashionclip_index.json     임베딩 순서 ↔ 상품 매핑

사용 예)  (프로젝트 루트에서)
    python src/fashionclip/embed.py
    python src/fashionclip/embed.py --limit 50   # 테스트용
"""

import argparse
import json
import os
import sys

import numpy as np

_HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(_HERE))  # src/
sys.path.insert(0, _HERE)                   # src/fashionclip/
import config          # noqa: E402
import common          # noqa: E402


def main():
    parser = argparse.ArgumentParser(description="FashionCLIP 이미지 임베딩 생성")
    parser.add_argument("--in", dest="infile", default=config.PRODUCTS_JSON)
    parser.add_argument("--limit", type=int, default=None, help="앞 N개만(테스트)")
    parser.add_argument("--batch-size", type=int, default=32)
    parser.add_argument("--device", default=None)
    parser.add_argument("--emb-out", default=config.EMB_NPY)
    parser.add_argument("--index-out", default=config.INDEX_JSON)
    args = parser.parse_args()

    with open(args.infile, encoding="utf-8") as f:
        products = json.load(f)["products"]
    if args.limit:
        products = products[:args.limit]

    # 1) 이미지 다운로드
    print(f"■ 이미지 다운로드 ({len(products)}개)")
    index = []
    for i, p in enumerate(products):
        img_url = p.get("thumbnail") or (p.get("images") or [None])[0]
        if not img_url:
            continue
        path = os.path.join(config.IMAGES_DIR, f"{p['id']}.jpg")
        if common.download_image(img_url, path):
            index.append({
                "id": p["id"], "title": p.get("title"), "brand": p.get("brand"),
                "category": p.get("category"), "price": p.get("price"),
                "url": p.get("url"), "image_path": path,
            })
        if (i + 1) % 100 == 0:
            print(f"    {i + 1}/{len(products)}")
    print(f"  다운로드 성공: {len(index)}개\n")

    # 2) 임베딩
    print("■ FashionCLIP 이미지 임베딩 생성")
    paths = [it["image_path"] for it in index]
    embeddings = common.embed_images(paths, batch_size=args.batch_size, device=args.device)

    # 3) 저장
    np.save(args.emb_out, embeddings)
    for i, it in enumerate(index):
        it["embed_index"] = i
    with open(args.index_out, "w", encoding="utf-8") as f:
        json.dump(index, f, ensure_ascii=False, indent=2)

    print(f"\n✔ 임베딩 {embeddings.shape} → {args.emb_out}")
    print(f"✔ 인덱스 {len(index)}개 → {args.index_out}")


if __name__ == "__main__":
    main()
