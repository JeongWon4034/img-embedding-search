# -*- coding: utf-8 -*-
"""
FashionCLIP 공통 유틸
---------------------
- 모델 로딩 (patrickjohncyh/fashion-clip)
- 이미지 다운로드(캐시)
- 이미지/텍스트 임베딩 생성 (512차원, L2 정규화)
"""

import os
import sys
import time

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))  # src/
import config  # noqa: E402

config.utf8_stdout()

MODEL_NAME = "patrickjohncyh/fashion-clip"

_model = _processor = _device = None


def _as_tensor(out):
    """get_*_features 반환값에서 (N,512) 임베딩 텐서 추출.

    transformers 버전에 따라 텐서 또는 BaseModelOutputWithPooling 반환 → 둘 다 처리.
    """
    import torch
    if torch.is_tensor(out):
        return out
    for attr in ("image_embeds", "text_embeds", "pooler_output"):
        v = getattr(out, attr, None)
        if v is not None:
            return v
    return out[0]


def load_model(device: str = None):
    global _model, _processor, _device
    if _model is not None:
        return _model, _processor, _device
    import torch
    from transformers import CLIPModel, CLIPProcessor
    if device is None:
        device = "cuda" if torch.cuda.is_available() else "cpu"
    _device = device
    print(f"■ FashionCLIP 모델 로딩 중... (device={device})")
    _model = CLIPModel.from_pretrained(MODEL_NAME).to(device).eval()
    _processor = CLIPProcessor.from_pretrained(MODEL_NAME)
    print("  로딩 완료")
    return _model, _processor, _device


def download_image(url: str, path: str, retries: int = 3) -> bool:
    if os.path.exists(path) and os.path.getsize(path) > 0:
        return True
    import requests
    for attempt in range(1, retries + 1):
        try:
            r = requests.get(url, timeout=20)
            r.raise_for_status()
            with open(path, "wb") as f:
                f.write(r.content)
            return True
        except Exception as exc:  # noqa: BLE001
            if attempt == retries:
                print(f"    ! 이미지 다운로드 실패: {url} ({exc})", file=sys.stderr)
                return False
            time.sleep(attempt)
    return False


def _embed_pil_batch(imgs, model, processor, device) -> np.ndarray:
    """PIL 이미지 한 배치 → (B,512) L2 정규화 임베딩."""
    import torch
    inputs = processor(images=imgs, return_tensors="pt").to(device)
    with torch.no_grad():
        feats = _as_tensor(model.get_image_features(**inputs))
    feats = feats / feats.norm(dim=-1, keepdim=True)
    return feats.cpu().numpy().astype("float32")


def embed_pil(images, batch_size: int = 32, device: str = None,
              progress: bool = False) -> np.ndarray:
    """메모리 위의 PIL 이미지 리스트를 임베딩한다(파일 저장 없이).

    증강본 재임베딩처럼 디스크에 쓸 필요가 없는 경우에 쓴다.
    색인 생성처럼 이미지 수가 많은 경로는 embed_images 를 쓸 것(배치 단위로만 연다).
    """
    model, processor, device = load_model(device)
    vectors, total = [], len(images)
    for i in range(0, total, batch_size):
        vectors.append(_embed_pil_batch(images[i:i + batch_size], model, processor, device))
        if progress:
            print(f"    임베딩 {min(i + batch_size, total)}/{total}")
    return np.concatenate(vectors, axis=0)


def embed_images(image_paths, batch_size: int = 32, device: str = None) -> np.ndarray:
    from PIL import Image
    model, processor, device = load_model(device)
    vectors, total = [], len(image_paths)
    for i in range(0, total, batch_size):
        imgs = []
        for p in image_paths[i:i + batch_size]:
            try:
                imgs.append(Image.open(p).convert("RGB"))
            except Exception:  # noqa: BLE001
                imgs.append(Image.new("RGB", (224, 224)))
        vectors.append(_embed_pil_batch(imgs, model, processor, device))
        print(f"    임베딩 {min(i + batch_size, total)}/{total}")
    return np.concatenate(vectors, axis=0)


def embed_texts(texts, batch_size: int = 64, device: str = None) -> np.ndarray:
    import torch
    model, processor, device = load_model(device)
    vectors = []
    for i in range(0, len(texts), batch_size):
        inputs = processor(text=texts[i:i + batch_size], return_tensors="pt",
                           padding=True, truncation=True).to(device)
        with torch.no_grad():
            feats = _as_tensor(model.get_text_features(**inputs))
        feats = feats / feats.norm(dim=-1, keepdim=True)
        vectors.append(feats.cpu().numpy().astype("float32"))
    return np.concatenate(vectors, axis=0)
