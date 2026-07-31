# 후루츠패밀리 크롤링 + FashionCLIP 분석

후루츠패밀리(fruitsfamily.com) 중고 패션 상품을 크롤링하고,
FashionCLIP으로 이미지 임베딩·유사 상품 검색·자동 태깅을 수행하는 프로젝트.

## 폴더 구조

```
pjt/
├── README.md
├── requirements.txt          의존성
├── .gitignore
├── DBA_설계_총정리.md          (별도 자료)
│
├── src/                      소스 코드
│   ├── config.py            경로 설정 (어디서 실행해도 동작)
│   ├── crawler/             크롤링
│   │   ├── crawler.py       ① 상품 크롤링 → data/*.json
│   │   └── to_csv.py        ② JSON → CSV 변환
│   ├── fashionclip/         FashionCLIP 파이프라인
│   │   ├── common.py        모델 로딩·임베딩 공통 함수
│   │   ├── embed.py         ③ 이미지 임베딩 생성
│   │   ├── search.py        ④ 유사 상품 검색/추천
│   │   ├── tag.py           ⑤ 자동 태깅/분류
│   │   ├── evaluate.py      ⑥ 유사검색 성능 검증
│   │   └── report.py        ⑦ 검증 결과 HTML 리포트
│   └── api/server.py        데모 API 서버 (런타임 torch 불필요)
│
├── data/                    데이터 산출물
│   ├── fruitsfamily_products.json    크롤링 원본
│   ├── fruitsfamily_products.csv     엑셀용
│   ├── fashionclip_embeddings.npy    이미지 임베딩 (N,512)
│   ├── fashionclip_index.json        임베딩 ↔ 상품 매핑
│   ├── fashionclip_tags.json/.csv    자동 태그
│   └── eval_report.json              검증 지표
│
├── docs/eval_report.html    검증 리포트 (썸네일 내장, 열면 바로 보임)
├── images/                  상품 이미지 (캐시, git 제외)
└── logs/                    실행 로그
```

## 설치

```bash
pip install -r requirements.txt
# GPU 사용 시 torch는 https://pytorch.org 에서 CUDA 빌드로 설치
```

## 사용법 (프로젝트 루트에서 실행)

### 1. 크롤링

```bash
python src/crawler/crawler.py                      # 전체 카테고리, 카테고리당 200개
python src/crawler/crawler.py --limit 500          # 카테고리당 최대 500개
python src/crawler/crawler.py --categories 상의 아우터 신발
python src/crawler/crawler.py --sort NEW           # 최신순 (기본: POPULAR)
python src/crawler/to_csv.py                        # JSON → CSV
```

> API 상한: 한 카테고리(필터)당 최대 약 4,000개까지 조회 가능.

### 2. FashionCLIP

```bash
# ③ 이미지 임베딩 생성 (이미지 다운로드 + 임베딩)
python src/fashionclip/embed.py
python src/fashionclip/embed.py --limit 50          # 테스트

# ④ 유사 상품 검색
python src/fashionclip/search.py --id 9158860
python src/fashionclip/search.py --idx 0 --topk 10 --same-category

# ⑤ 자동 태깅 (색상/아이템/패턴/스타일)
python src/fashionclip/tag.py
```

### 3. 유사검색 성능 검증

```bash
# ⑥ 지표 측정 → data/eval_report.json
python src/fashionclip/evaluate.py
python src/fashionclip/evaluate.py --skip-robust     # 재임베딩 생략(수초)
python src/fashionclip/evaluate.py --sample 300      # 견고성 표본 늘리기

# ⑦ HTML 리포트 → docs/eval_report.html
python src/fashionclip/report.py
```

측정 항목은 세 가지다.

| 항목 | 방법 | 정답 출처 |
| --- | --- | --- |
| 검색 정확도 `P@K` | 전 상품을 쿼리로 돌려 Top-K 중 같은 카테고리/브랜드 비율 | 크롤링된 카테고리·브랜드 라벨(프록시) |
| 근접중복 | 코사인이 임계값을 넘는 쌍 개수 | 불필요 |
| 견고성 `Recall@1` | 압축·리사이즈·크롭·회전 등으로 변형한 쿼리로 원본을 되찾는지 | 변형 전 원본 = 100% 확실 |

## 검증 결과 (1,559건 색인 기준)

| 지표 | 값 | 비고 |
| --- | --- | --- |
| 카테고리 `P@1` | **85.8%** | 랜덤 기준선 7.6% 대비 11.2배 |
| 카테고리 `P@5` | 82.9% | |
| 브랜드 `P@5` | 19.3% | 랜덤 기준선 0.7% |
| 변형 쿼리 `Recall@1` | **99.6%** | 표본 150개 × 변형 7종 = 1,050회 |
| 변형 쿼리 `Recall@5` | 100.0% | 변형 7종 모두 중앙 순위 1위 |
| 근접중복 | 8쌍 | 1,214,461쌍 중 · 6쌍은 코사인 1.0000(동일 이미지 재등록) |

- 가장 약한 카테고리는 원피스(P@5 65.0%)·상의(66.5%), 가장 강한 쪽은 가방(93.7%)·신발(93.0%).
  상의/원피스는 실루엣이 서로 겹쳐 혼동되는 것으로 보인다.
- **유사도 임계값**: 다른 카테고리 쌍의 코사인 상위 1%가 0.632이므로, 그 위만 남기면
  무관한 결과가 거의 섞이지 않는다. 실제 Top-1 점수는 평균 0.744(p10 0.624).
- 견고성이 99.6%라는 건 "사용자가 찍은 사진으로 검색"이 실무에서 동작한다는 뜻이다.
  좌우반전(hflip)에서도 99.3%가 복원돼, 촬영 각도 차이에 민감하지 않다.

## 데이터 필드

**상품(products)**: `id, title, brand, category, price, original_price, discount_rate,
size, condition, condition_ko, status, view_count, like_count, created_at,
thumbnail, images, url`

**자동 태그**: `tag_item, tag_color, tag_pattern, tag_style` (+ 영어 `_en`, 유사도 `scores`)

## 참고
- robots.txt 전체 허용 확인(2026-07 기준). 수집 데이터는 개인 중고 매물이므로 재배포·상업적 이용 시 저작권·개인정보 확인 권장.
- FashionCLIP은 영어 학습 모델 → 이미지 기반 기능이 가장 정확. 한글 텍스트 검색은 정확도가 낮을 수 있음.
