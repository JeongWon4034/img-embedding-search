# -*- coding: utf-8 -*-
"""
후루츠패밀리(fruitsfamily.com) 상품 크롤러
------------------------------------------------
사이트 내부 GraphQL API를 호출해 옷/패션 상품 정보를 수집하고 JSON으로 저장.

- API : https://api.production.fruitsfamily.com/graphql
- 쿼리: searchProducts(filter, limit, offset, sort)  (offset 페이지네이션)
- 인증 불필요 / robots.txt 전체 허용
- API 상한: 한 필터당 offset 3960(=약 4000개)까지만 조회 가능

사용 예)  (프로젝트 루트에서)
    python src/crawler/crawler.py
    python src/crawler/crawler.py --limit 500
    python src/crawler/crawler.py --categories 상의 아우터 신발
    python src/crawler/crawler.py --sort NEW
"""

import argparse
import json
import os
import sys
import time
from datetime import datetime, timezone

import requests

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))  # src/
import config  # noqa: E402

config.utf8_stdout()

API_URL = "https://api.production.fruitsfamily.com/graphql"

ALL_CATEGORIES = [
    "상의", "아우터", "하의", "신발", "가방", "모자",
    "액세서리", "주얼리", "치마", "원피스", "향수", "라이프", "굿즈",
]
VALID_SORTS = ("POPULAR", "NEW")
PAGE_SIZE = 40

CONDITION_KO = {
    "NEW": "새 상품",
    "NEW_WITH_TAG": "새 상품(택 포함)",
    "GOOD_CONDITION": "상태 좋음",
    "LIGHTLY_WORN": "사용감 적음",
    "WORN": "사용감 있음",
    "HEAVILY_WORN": "사용감 많음",
}

QUERY = """
query SearchProducts($filter: ProductFilter, $limit: Int, $offset: Int, $sort: String) {
  searchProducts(filter: $filter, limit: $limit, offset: $offset, sort: $sort) {
    id title brand category price original_price discount_rate size condition status
    view_count like_count createdAt resizedSmallImages
  }
}
"""

BASE36 = "0123456789abcdefghijklmnopqrstuvwxyz"


def to_base36(n: int) -> str:
    n = int(n)
    if n == 0:
        return "0"
    out = ""
    while n > 0:
        n, r = divmod(n, 36)
        out = BASE36[r] + out
    return out


def product_url(numeric_id) -> str:
    return f"https://fruitsfamily.com/product/{to_base36(numeric_id)}"


def make_session() -> requests.Session:
    s = requests.Session()
    s.headers.update({
        "content-type": "application/json",
        "origin": "https://fruitsfamily.com",
        "referer": "https://fruitsfamily.com/",
        "user-agent": ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
                       "AppleWebKit/537.36 (KHTML, like Gecko) "
                       "Chrome/126.0 Safari/537.36"),
    })
    return s


def fetch_page(session, category, offset, sort, retries=3):
    variables = {
        "filter": {"category": category} if category else {},
        "limit": PAGE_SIZE, "offset": offset, "sort": sort,
    }
    payload = {"query": QUERY, "variables": variables}
    for attempt in range(1, retries + 1):
        try:
            resp = session.post(API_URL, json=payload, timeout=20)
            resp.raise_for_status()
            data = resp.json()
            if "errors" in data:
                raise RuntimeError(data["errors"])
            return data["data"]["searchProducts"] or []
        except Exception as exc:  # noqa: BLE001
            wait = attempt * 2
            print(f"    ! 요청 실패({attempt}/{retries}): {exc} → {wait}s 후 재시도",
                  file=sys.stderr)
            time.sleep(wait)
    raise RuntimeError(f"'{category}' offset={offset} {retries}회 실패")


def normalize(raw: dict) -> dict:
    images = raw.get("resizedSmallImages") or []
    return {
        "id": raw.get("id"),
        "title": raw.get("title"),
        "brand": raw.get("brand"),
        "category": raw.get("category"),
        "price": raw.get("price"),
        "original_price": raw.get("original_price"),
        "discount_rate": raw.get("discount_rate"),
        "size": raw.get("size"),
        "condition": raw.get("condition"),
        "condition_ko": CONDITION_KO.get(raw.get("condition"), raw.get("condition")),
        "status": raw.get("status"),
        "view_count": raw.get("view_count"),
        "like_count": raw.get("like_count"),
        "created_at": raw.get("createdAt"),
        "thumbnail": images[0] if images else None,
        "images": images,
        "url": product_url(raw["id"]) if raw.get("id") else None,
    }


def crawl_category(session, category, max_items, sort, delay):
    collected, offset = [], 0
    while len(collected) < max_items:
        batch = fetch_page(session, category, offset, sort)
        if not batch:
            break
        collected.extend(batch)
        print(f"    offset {offset:>5} → +{len(batch)}개 (누적 {len(collected)})")
        offset += PAGE_SIZE
        if len(batch) < PAGE_SIZE:
            break
        time.sleep(delay)
    return collected[:max_items]


def main():
    parser = argparse.ArgumentParser(description="후루츠패밀리 상품 크롤러")
    parser.add_argument("--categories", nargs="*", default=None)
    parser.add_argument("--limit", type=int, default=200, help="카테고리당 최대 개수")
    parser.add_argument("--sort", choices=VALID_SORTS, default="POPULAR")
    parser.add_argument("--delay", type=float, default=0.7)
    parser.add_argument("--out", default=config.PRODUCTS_JSON)
    args = parser.parse_args()

    categories = args.categories if args.categories else ALL_CATEGORIES
    session = make_session()

    print("■ 후루츠패밀리 크롤링 시작")
    print(f"  카테고리: {', '.join(categories)}")
    print(f"  정렬: {args.sort} / 카테고리당 최대 {args.limit}개\n")

    all_products, seen_ids, per_category = [], set(), {}
    for cat in categories:
        print(f"[{cat}] 수집 중...")
        raw_items = crawl_category(session, cat, args.limit, args.sort, args.delay)
        added = 0
        for raw in raw_items:
            if raw.get("id") in seen_ids:
                continue
            seen_ids.add(raw.get("id"))
            all_products.append(normalize(raw))
            added += 1
        per_category[cat] = added
        print(f"[{cat}] 완료 → {added}개\n")

    result = {
        "source": "https://fruitsfamily.com",
        "api": API_URL,
        "crawled_at": datetime.now(timezone.utc).isoformat(),
        "sort": args.sort,
        "total": len(all_products),
        "count_by_category": per_category,
        "products": all_products,
    }
    with open(args.out, "w", encoding="utf-8") as f:
        json.dump(result, f, ensure_ascii=False, indent=2)

    print("=" * 40)
    print(f"✔ 총 {len(all_products)}개 저장 → {args.out}")
    for cat, n in per_category.items():
        print(f"  {cat}: {n}")


if __name__ == "__main__":
    main()
