# -*- coding: utf-8 -*-
"""
크롤링 JSON → CSV 변환기
사용 예)  python src/crawler/to_csv.py
"""

import argparse
import csv
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))  # src/
import config  # noqa: E402

config.utf8_stdout()

COLUMNS = [
    "id", "title", "brand", "category",
    "price", "original_price", "discount_rate",
    "size", "condition", "condition_ko", "status",
    "view_count", "like_count", "created_at",
    "thumbnail", "image_count", "images", "url",
]


def main():
    parser = argparse.ArgumentParser(description="상품 JSON → CSV 변환")
    parser.add_argument("--in", dest="infile", default=config.PRODUCTS_JSON)
    parser.add_argument("--out", dest="outfile", default=config.PRODUCTS_CSV)
    args = parser.parse_args()

    with open(args.infile, encoding="utf-8") as f:
        products = json.load(f).get("products", [])

    # utf-8-sig(BOM) → Excel 한글 안 깨짐
    with open(args.outfile, "w", encoding="utf-8-sig", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=COLUMNS, extrasaction="ignore")
        writer.writeheader()
        for p in products:
            images = p.get("images") or []
            row = dict(p)
            row["image_count"] = len(images)
            row["images"] = " | ".join(images)
            writer.writerow(row)

    print(f"✔ {len(products)}개 → {args.outfile}")


if __name__ == "__main__":
    main()
