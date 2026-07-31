# -*- coding: utf-8 -*-
"""
후루츠패밀리 인기 브랜드 크롤러 (이름만)
------------------------------------------------
사이트 내부 GraphQL의 getRecommendBrandsCached(인기순 랭킹 브랜드)를 페이지네이션해
브랜드 이름을 전부 수집한다.

- API : https://api.production.fruitsfamily.com/graphql
- 쿼리: getRecommendBrandsCached(offset, limit)  (인기순, 약 1,935개)
- 인증 불필요 / 전체 브랜드(수천개+)와 달리 offset 캡에 안 걸려 100% 수집 가능

사용 예)  (프로젝트 루트에서)
    python src/crawler/brands.py
    python src/crawler/brands.py --limit-total 100   # 상위 100개만(테스트)
"""

import argparse
import csv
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
PAGE_SIZE = 100  # API 최대 페이지 크기

QUERY = """
query RecommendBrands($offset: Int, $limit: Int) {
  getRecommendBrandsCached(offset: $offset, limit: $limit) {
    id
    name
    name_kr
  }
}
"""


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


def fetch_page(session, offset, retries=3):
    payload = {"query": QUERY, "variables": {"offset": offset, "limit": PAGE_SIZE}}
    for attempt in range(1, retries + 1):
        try:
            resp = session.post(API_URL, json=payload, timeout=20)
            resp.raise_for_status()
            data = resp.json()
            if "errors" in data:
                raise RuntimeError(data["errors"])
            return data["data"]["getRecommendBrandsCached"] or []
        except Exception as exc:  # noqa: BLE001
            wait = attempt * 2
            print(f"    ! 요청 실패({attempt}/{retries}): {exc} → {wait}s 후 재시도",
                  file=sys.stderr)
            time.sleep(wait)
    raise RuntimeError(f"offset={offset} {retries}회 실패")


def main():
    parser = argparse.ArgumentParser(description="후루츠패밀리 인기 브랜드 이름 크롤러")
    parser.add_argument("--limit-total", type=int, default=None,
                        help="상위 N개만 수집(테스트용). 기본: 전체")
    parser.add_argument("--delay", type=float, default=0.5, help="요청 간 대기(초)")
    parser.add_argument("--json-out", default=config.BRANDS_JSON)
    parser.add_argument("--csv-out", default=config.BRANDS_CSV)
    args = parser.parse_args()

    session = make_session()
    print("■ 인기 브랜드 크롤링 시작 (getRecommendBrandsCached)\n")

    brands = []
    seen_ids = set()
    offset = 0
    while True:
        batch = fetch_page(session, offset)
        if not batch:
            break
        for raw in batch:
            if not raw:  # null 항목 방어
                continue
            pid = raw.get("id")
            if pid in seen_ids:  # 안전용 중복 제거
                continue
            seen_ids.add(pid)
            brands.append({
                "rank": len(brands) + 1,          # 인기 랭킹(1부터)
                "id": pid,
                "name": raw.get("name"),          # 영문/로마자
                "name_kr": raw.get("name_kr"),    # 한글(없을 수 있음)
            })
        print(f"    offset {offset:>5} → +{len(batch)}개 (누적 {len(brands)})")

        if args.limit_total and len(brands) >= args.limit_total:
            brands = brands[:args.limit_total]
            break
        if len(batch) < PAGE_SIZE:  # 마지막 페이지
            break
        offset += PAGE_SIZE
        time.sleep(args.delay)

    result = {
        "source": "https://fruitsfamily.com",
        "api": API_URL,
        "query": "getRecommendBrandsCached",
        "crawled_at": datetime.now(timezone.utc).isoformat(),
        "total": len(brands),
        "brands": brands,
    }
    with open(args.json_out, "w", encoding="utf-8") as f:
        json.dump(result, f, ensure_ascii=False, indent=2)

    # utf-8-sig(BOM) → Excel 한글 안 깨짐
    with open(args.csv_out, "w", encoding="utf-8-sig", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=["rank", "id", "name", "name_kr"])
        writer.writeheader()
        for b in brands:
            writer.writerow(b)

    print("=" * 40)
    print(f"✔ 인기 브랜드 총 {len(brands)}개 저장")
    print(f"  - {args.json_out}")
    print(f"  - {args.csv_out}")
    print("\n[상위 5개 미리보기]")
    for b in brands[:5]:
        print(f"  {b['rank']}. {b['name']} / {b['name_kr']}")


if __name__ == "__main__":
    main()
