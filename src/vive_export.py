# -*- coding: utf-8 -*-
"""
VIVE 임베딩 → 백엔드 리소스 JSON 내보내기
------------------------------------------
vive_embeddings.npy + vive_index.json 을 백엔드가 읽는 형식
({productId: [512 floats]})으로 변환해 저장소 리소스에 떨어뜨린다.

재색인 전체 절차 (상품이 늘었을 때):
    python src/vive_fetch.py                                   # ① 상품 목록 수집
    python src/fashionclip/embed.py --in data/vive_products.json \
        --emb-out data/vive_embeddings.npy --index-out data/vive_index.json   # ② 임베딩
    python src/vive_export.py                                  # ③ 백엔드 리소스로
    → 백엔드 커밋·머지하면 배포 반영
"""

import json
import os
import sys

import numpy as np

sys.stdout.reconfigure(encoding="utf-8")

_HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, _HERE)
import config  # noqa: E402

EMB = os.path.join(config.DATA_DIR, "vive_embeddings.npy")
INDEX = os.path.join(config.DATA_DIR, "vive_index.json")
DST = r"C:\Users\SSAFY\Desktop\S15P11A207\backend\src\main\resources\similarity\vive_embeddings.json"


def main():
    emb = np.load(EMB)
    with open(INDEX, encoding="utf-8") as f:
        index = json.load(f)

    out = {}
    for it in index:
        v = emb[it["embed_index"]]
        # 5자리 반올림: 정규화 벡터라 유사도 오차가 무시 가능한 수준이고 파일이 절반으로 준다
        out[str(it["id"])] = [round(float(x), 5) for x in v]

    os.makedirs(os.path.dirname(DST), exist_ok=True)
    with open(DST, "w", encoding="utf-8") as f:
        json.dump(out, f, separators=(",", ":"))
    print(f"OK {len(out)}건 → {DST} ({os.path.getsize(DST) // 1024}KB)")


if __name__ == "__main__":
    main()
