# -*- coding: utf-8 -*-
"""
VIVE 상품 목록 → embed.py 입력 JSON 변환
-----------------------------------------
배포 서비스의 공개 상품 API를 커서 페이징으로 전부 순회해서
embed.py 가 읽는 형식(data/vive_products.json)으로 저장한다.

썸네일 URL 은 두 종류가 섞여 있고 둘 다 그대로 다운로드 가능하다:
  - 크롤링 상품: fruitsfamily 원본 URL (만료 없음)
  - 직접 등록 상품: S3 presigned URL (1시간 만료 → 받은 직후 바로 embed 돌릴 것)

사용:  python src/vive_fetch.py
출력:  data/vive_products.json
"""

import json
import os
import sys

import requests

_HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, _HERE)
import config  # noqa: E402

config.utf8_stdout()

BASE = "https://i15a207.p.ssafy.io"
OUT = os.path.join(config.DATA_DIR, "vive_products.json")


def main():
    products = []
    cursor = None
    page = 0
    while True:
        params = {"size": 100}
        if cursor:
            params["cursor"] = cursor
        r = requests.get(f"{BASE}/api/v1/products", params=params, timeout=20)
        r.raise_for_status()
        data = r.json()["data"]
        items = data.get("items") or []
        page += 1
        for it in items:
            thumb = it.get("thumbnailUrl")
            if not thumb:
                continue  # 이미지 없는 상품은 임베딩 대상이 아니다
            products.append({
                "id": it["productId"],
                "title": it.get("title"),
                "brand": it.get("brandName"),
                "category": None,
                "price": it.get("price"),
                "url": f"{BASE}/products/{it['productId']}",
                "thumbnail": thumb,
            })
        print(f"  page {page}: {len(items)}건 (누적 썸네일 보유 {len(products)}건)")
        cursor = data.get("nextCursor")
        if not cursor:
            break

    with open(OUT, "w", encoding="utf-8") as f:
        json.dump({"products": products}, f, ensure_ascii=False, indent=2)
    print(f"\n✔ {len(products)}개 상품 → {OUT}")
    print("   바로 이어서 실행: python src/fashionclip/embed.py --in data/vive_products.json"
          " --emb-out data/vive_embeddings.npy --index-out data/vive_index.json")


if __name__ == "__main__":
    main()
