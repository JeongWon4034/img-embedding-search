# -*- coding: utf-8 -*-
"""
FashionCLIP 데모 API 서버 (FastAPI)
-----------------------------------
미리 계산해둔 임베딩/태그를 이용해 검색·태깅 결과를 REST로 제공한다.
런타임에는 torch가 필요 없다(numpy만 사용) → 빠르게 뜨고 가볍다.

나중에 스프링 백엔드는 이 API를 그대로 HTTP 호출하면 된다.
    예) GET http://localhost:8000/api/similar/9158860

실행 (프로젝트 루트에서):
    python src/api/server.py
    # 또는
    uvicorn src.api.server:app --reload --port 8000

접속:
    데모 페이지 : http://localhost:8000/
    API 문서    : http://localhost:8000/docs
"""

import json
import os
import sys

import numpy as np
from fastapi import FastAPI, HTTPException, Query
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse
from fastapi.staticfiles import StaticFiles

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))  # src/
import config  # noqa: E402

STATIC_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "static")

app = FastAPI(title="FruitsFamily FashionCLIP API", version="1.0")

# 스프링 등 다른 오리진에서 호출할 수 있도록 CORS 허용(데모용 전체 허용)
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"], allow_methods=["*"], allow_headers=["*"],
)


# ----------------------------------------------------------------------
# 데이터 로딩 (서버 시작 시 1회)
# ----------------------------------------------------------------------
class Store:
    def __init__(self):
        self.embeddings = None      # (N,512)
        self.index = []             # embed_index 순서의 상품 리스트
        self.id2product = {}        # id → 전체 상품 메타(썸네일 포함)
        self.id2tags = {}           # id → 태그
        self.id2row = {}            # id → 임베딩 행 번호
        self.load()

    def load(self):
        # 크롤링 원본(썸네일 URL 등)
        if os.path.exists(config.PRODUCTS_JSON):
            with open(config.PRODUCTS_JSON, encoding="utf-8") as f:
                for p in json.load(f)["products"]:
                    self.id2product[str(p["id"])] = p

        # 임베딩 + 인덱스
        if os.path.exists(config.EMB_NPY) and os.path.exists(config.INDEX_JSON):
            self.embeddings = np.load(config.EMB_NPY)
            with open(config.INDEX_JSON, encoding="utf-8") as f:
                self.index = json.load(f)
            for row, it in enumerate(self.index):
                self.id2row[str(it["id"])] = row

        # 태그
        if os.path.exists(config.TAGS_JSON):
            with open(config.TAGS_JSON, encoding="utf-8") as f:
                for t in json.load(f):
                    self.id2tags[str(t["id"])] = t

    def card(self, pid):
        """상품 카드용 최소 정보(썸네일 포함) 구성."""
        pid = str(pid)
        p = self.id2product.get(pid, {})
        t = self.id2tags.get(pid, {})
        return {
            "id": pid,
            "title": p.get("title"),
            "brand": p.get("brand"),
            "category": p.get("category"),
            "price": p.get("price"),
            "thumbnail": p.get("thumbnail"),
            "url": p.get("url"),
            "tags": {
                "item": t.get("tag_item"),
                "color": t.get("tag_color"),
                "pattern": t.get("tag_pattern"),
                "style": t.get("tag_style"),
            } if t else None,
        }


store = Store()


# ----------------------------------------------------------------------
# API 엔드포인트
# ----------------------------------------------------------------------
@app.get("/api/health")
def health():
    return {
        "status": "ok",
        "embedded_products": 0 if store.embeddings is None else int(store.embeddings.shape[0]),
        "total_products": len(store.id2product),
        "tagged_products": len(store.id2tags),
    }


@app.get("/api/products")
def list_products(
    limit: int = Query(30, ge=1, le=200),
    offset: int = Query(0, ge=0),
    category: str = Query(None),
):
    """임베딩이 있는 상품 목록(썸네일 포함). 데모에서 고르는 용도."""
    items = store.index
    if category:
        items = [it for it in items if it.get("category") == category]
    total = len(items)
    page = items[offset:offset + limit]
    return {
        "total": total,
        "offset": offset,
        "limit": limit,
        "products": [store.card(it["id"]) for it in page],
    }


@app.get("/api/similar/{pid}")
def similar(pid: str, topk: int = Query(8, ge=1, le=50), same_category: bool = False):
    """상품 pid와 시각적으로 비슷한 상품 Top-K (코사인 유사도)."""
    if store.embeddings is None:
        raise HTTPException(503, "임베딩이 아직 준비되지 않았습니다. embed.py를 먼저 실행하세요.")
    if str(pid) not in store.id2row:
        raise HTTPException(404, f"id={pid} 에 대한 임베딩이 없습니다.")

    base = store.id2row[str(pid)]
    sims = store.embeddings @ store.embeddings[base]
    base_cat = store.index[base].get("category")

    results = []
    for i in np.argsort(-sims):
        i = int(i)
        if i == base:
            continue
        it = store.index[i]
        if same_category and it.get("category") != base_cat:
            continue
        card = store.card(it["id"])
        card["score"] = round(float(sims[i]), 4)
        results.append(card)
        if len(results) >= topk:
            break

    return {"base": store.card(pid), "results": results}


@app.get("/api/tags/{pid}")
def tags(pid: str):
    """상품 pid의 자동 태그(색상/아이템/패턴/스타일)."""
    t = store.id2tags.get(str(pid))
    if not t:
        raise HTTPException(404, f"id={pid} 태그가 없습니다.")
    return t


# ----------------------------------------------------------------------
# 데모 정적 페이지
# ----------------------------------------------------------------------
if os.path.isdir(STATIC_DIR):
    app.mount("/static", StaticFiles(directory=STATIC_DIR), name="static")

    @app.get("/")
    def demo_page():
        return FileResponse(os.path.join(STATIC_DIR, "index.html"))


if __name__ == "__main__":
    import uvicorn
    uvicorn.run(app, host="127.0.0.1", port=8000)
