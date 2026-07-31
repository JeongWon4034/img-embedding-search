# -*- coding: utf-8 -*-
"""
프로젝트 공통 경로 설정
-----------------------
모든 스크립트는 여기서 경로를 가져다 쓴다.
__file__ 기준으로 프로젝트 루트를 계산하므로,
어느 폴더에서 실행하든 경로가 깨지지 않는다.
"""

import os
import sys

# src/config.py → 루트는 두 단계 위
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

DATA_DIR = os.path.join(ROOT, "data")
IMAGES_DIR = os.path.join(ROOT, "images")
LOGS_DIR = os.path.join(ROOT, "logs")

# 크롤링 산출물
PRODUCTS_JSON = os.path.join(DATA_DIR, "fruitsfamily_products.json")
PRODUCTS_CSV = os.path.join(DATA_DIR, "fruitsfamily_products.csv")

# 브랜드 산출물
BRANDS_JSON = os.path.join(DATA_DIR, "fruitsfamily_brands.json")
BRANDS_CSV = os.path.join(DATA_DIR, "fruitsfamily_brands.csv")

# FashionCLIP 산출물
EMB_NPY = os.path.join(DATA_DIR, "fashionclip_embeddings.npy")
INDEX_JSON = os.path.join(DATA_DIR, "fashionclip_index.json")
TAGS_JSON = os.path.join(DATA_DIR, "fashionclip_tags.json")
TAGS_CSV = os.path.join(DATA_DIR, "fashionclip_tags.csv")

for _d in (DATA_DIR, IMAGES_DIR, LOGS_DIR):
    os.makedirs(_d, exist_ok=True)


def utf8_stdout():
    """Windows 콘솔(cp949)에서도 한글이 안 깨지게 표준출력을 UTF-8로."""
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(encoding="utf-8")
        except Exception:  # noqa: BLE001
            pass
