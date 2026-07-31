# 빈티지 라이브 커머스 — DBA + 유사상품 이미지검색 설계 총정리

> 기능 명세서(v0.1) 기반. **내 담당 = DBA + "사진으로 비슷한 옷 찾기"(지그재그 스타일 이미지 유사도 검색)**.
> 두 담당이 사실상 같은 기술축(Postgres + pgvector 벡터검색)이라 하나로 묶어 설계.

---

## 목차
- **Part 1. DBA 설계** (DB 전반)
- **Part 2. 사진으로 비슷한 옷 찾기** (이미지 유사도 검색 — 내 신규 담당)
- **Part 3. 통합 작업 체크리스트 & 열린 질문**

---
---

# Part 1. DBA 설계

## 1-0. 한 줄 요약
> **DB(Postgres)는 "확정된 사실·돈·주문·감사기록"만 책임지고, 실시간으로 빠르게 흐르는 것(STT 청크·시청자수·선점 락)은 Redis가 맡는다.** DBA의 핵심 일은 이 둘의 경계를 긋고, 정합성(중복 판매 0건)을 물리적으로 보장하는 것.

## 1-1. DBA 핵심 원칙 5가지
| # | 원칙 | 이유 |
|---|---|---|
| 1 | **진실의 원천은 항상 DB** | Redis는 성능·UX용 캐시. "중복 판매 0건"(NFR-05)의 최종 보증은 DB 제약조건. |
| 2 | **핫패스는 Redis, 영속화는 체크포인트** | STT 청크·시청자수·선점을 매번 DB에 쓰면 안 됨. 의미 있는 순간에만 Postgres 기록. |
| 3 | **돈은 정수(BIGINT·원), 시각은 timestamptz(UTC)** | float 금액 금지, 로컬시간 저장 금지. |
| 4 | **큰 바이너리는 S3, DB엔 참조(key)만** | 이미지·썸네일·녹화영상은 S3. Postgres엔 `s3_key`만. |
| 5 | **상태는 값이 아니라 이력으로** | `status` 컬럼만 두지 말고 전이 이력 테이블로. 분쟁(ADMIN-04) 대응 필수. |

## 1-2. STT 10초 청크 처리 — DB가 할 일 vs 아닌 일 ⭐
**청크마다 Postgres에 INSERT 하면 안 됨.** DB가 로그 테이블로 전락하고 부하 폭증.

```
[AI Agent] ──STT 10초 청크──(WS/gRPC)──> [백엔드 앱]
                                             │
          ┌──────────────────────────────────┼──────────────────────────┐
          ▼ (핫패스 = 실시간)                 ▼ (영속화 = 체크포인트만)
    Redis 롤링 버퍼                      Postgres `stt_transcripts`
    - 방송별 최근 60초 발화              - 판매자 "상품 등록" 누른 순간
    - List/Stream, TTL 자동소멸          - 그 상품과 연결된 발화 구간만 1회 저장
```
| 단계 | 담당 | DB 관여 |
|---|---|---|
| 청크 수신·라우팅 | 백엔드 앱 | ❌ |
| 실시간 발화 버퍼(60초) | Redis | ❌ |
| 트리거 시점 발화 영속화 | Postgres `stt_transcripts` | ✅ (트리거당 1회) |

> **결론:** 청크를 받아 넘기는 건 앱·Redis의 일. DB는 "판매자가 상품 확정한 순간, 근거 발화만 1회 저장"만 한다.
> (참고: LiveKit Agent·STT·프롬프트 구현은 **AI 담당** 몫. DBA는 버퍼/저장 구조만.)

## 1-3. 저장소 역할 분담
| 데이터 | 저장소 |
|---|---|
| 유저·상품·주문·결제·정산·채팅이력 | **PostgreSQL** (진실의 원천) |
| 선점 락 / 선점 만료 타이머 | **Redis** `SET NX PX` (+ DB 부분유니크 이중화) |
| STT 실시간 버퍼 | **Redis** List/Stream + TTL |
| 시청자 수 카운터 | **Redis** INCR/DECR |
| 상품 상태 실시간 브로드캐스트 | **Redis Pub/Sub** + LiveKit 데이터채널 |
| 이미지·썸네일·키프레임·녹화 | **S3** (DB엔 s3_key만) |
| 결제 웹훅 멱등키 | **PostgreSQL** payment_events |
| **상품/카탈로그 이미지 임베딩** | **PostgreSQL + pgvector** (Part 2) |

## 1-4. 테이블 설계 (P0 중심)
> 공통: PK `bigserial`/`uuid`, 시각 `timestamptz`, 금액 `bigint`, `created_at`/`updated_at` 기본.

**AUTH** — `users`(P0), `seller_profiles`(P1)
**LIVE** — `broadcasts`(P0): status(scheduled/live/ended), livekit_room, thumbnail_s3_key
**PROD** — `products`(P0), `product_status_history`(P0)
**AI** — `stt_transcripts`(P0), `ai_extractions`(P0: draft_json/final_json/model/prompt_version/cost)
**ORD** — `reservations`(P0), `orders`(P0), `payment_events`(P0), `shipments`/`settlements`(P1)
**CHAT** — `chat_messages`(P0 승격), `banned_words`(P1)

> `products` 핵심: `broadcast_id`(**nullable** — 방송 종료 후 생존), `attributes`(JSONB), `condition`+`defects_confirmed`(하자 고지), `thumbnail_s3_key`, `price`(bigint), `status`(on_sale/reserved/sold/canceled), `ai_assisted`, **재고 컬럼 없음(1점물)**.

## 1-5. 동시성·정합성 (DBA 최우선)
- **선점 락 이중화**: Redis `SET NX PX 180000` + `orders` 부분유니크 `UNIQUE(product_id) WHERE status IN (활성)` → **중복 판매 물리적 0건**
- **3분 타이머 만료**: `reservations.expires_at` + **주기 스윕 잡**(10초) + Redis keyspace notification 보조
- **멱등성**: `payment_events.idempotency_key UNIQUE` → 웹훅 중복·순서역전 흡수
- **상태 머신**: `product.status`는 orders 파생 캐시, 전이는 `product_status_history` 기록

## 1-6. 핵심 인덱스
| 테이블 | 인덱스 | 목적 |
|---|---|---|
| `orders` | `UNIQUE(product_id) WHERE status IN (활성)` | 중복판매 0건 ⭐ |
| `reservations` | `UNIQUE(product_id) WHERE status='active'` | 동시선점 1인 |
| `payment_events` | `UNIQUE(idempotency_key)` | 웹훅 멱등 |
| `broadcasts` | `(status, scheduled_at)` | 방송 목록 |
| `chat_messages` | `(broadcast_id, created_at)` | 채팅 이력 |

## 1-7. 개인정보·보안·보존
- 컬럼 암호화: 배송지·연락처·정산계좌·사업자번호·본인인증 (pgcrypto/KMS)
- 카드정보 비저장(NFR-07)
- 보존(전자상거래법) vs 파기(개인정보) 충돌 → 필드 분리 + soft delete + 마스킹 배치
- STT/채팅 원문 PII 마스킹

---
---

# Part 2. 사진으로 비슷한 옷 찾기 (이미지 유사도 검색) 🔍

> 지그재그 "이미지 검색"과 동일 개념: **사진 1장 → 시각적으로 비슷한 옷 상품 Top-K 반환.**
> 핵심 기술 = **이미지 임베딩 + 벡터 유사도 검색(ANN)**. → **Postgres pgvector로 DBA가 통째로 소화 가능.**

## 2-1. 기능 정의 & 흐름
```
[오프라인 색인 구축]  ← 여기서 크롤링이 들어옴
크롤링 → 상품 이미지 수집(S3) → 임베딩 모델 → 벡터 → pgvector 저장 + HNSW 색인

[온라인 검색]
사용자 사진 업로드 → (같은)임베딩 모델 → 쿼리 벡터
                                          → pgvector ANN 검색(cosine)
                                          → Top-K 유사 상품 반환
```
- **오프라인**: 미리 카탈로그 상품들을 벡터로 색인해 둠 (배치)
- **온라인**: 쿼리 사진만 즉석 임베딩 → 색인에서 최근접 이웃 검색 (수십 ms)

## 2-2. 임베딩 모델 선택
> 반드시 **색인·쿼리에 같은 모델·같은 버전** 사용 (다르면 벡터공간이 달라 검색 무의미).

| 모델 | 특징 | 추천도 |
|---|---|---|
| **FashionCLIP** | CLIP을 패션 데이터로 파인튜닝. 옷 유사도에 최적 | ⭐⭐⭐ (1순위) |
| **SigLIP / CLIP** | 범용 이미지-텍스트 임베딩 | ⭐⭐ (대안) |
| **DINOv2** | 순수 시각특징. 텍스처·형태 유사에 강함 | ⭐⭐ (대안) |

- 차원: 512~768. **L2 정규화 후 cosine 거리** 사용.
- 이 모델군은 앞서 논의한 "장면전환 감지(트리거)"와 **기술 공유** → 나중에 재활용 가능.

## 2-3. 저장·검색 = pgvector (내 담당에 완벽히 맞음)
- **별도 벡터DB(Milvus/Qdrant/Faiss) 불필요** — 이미 쓰는 Postgres 안에서 해결 → 인프라 추가 0, 운영 단순.
- `vector(512)` 컬럼 + **HNSW 인덱스** + cosine 연산자.
- 카탈로그가 수천~수십만 규모면 pgvector로 충분.

## 2-4. 테이블 설계
**`catalog_items`** — 크롤링/수집한 검색 대상 상품
```
id              bigserial PK
source_site     text            -- 수집 출처 (사이트명)
source_url      text UNIQUE     -- 원본 URL (중복 방지 키)
title           text
brand           text
category        text            -- 상의/하의/아우터 등 (필터용)
price           bigint          -- 참고가 (있으면)
image_s3_key    text            -- 이미지는 S3, 여긴 키만
image_hash      text            -- 이미지 중복 감지 (perceptual hash)
status          text            -- active / stale / removed
crawled_at      timestamptz
created_at      timestamptz
```

**`catalog_embeddings`** — 이미지 벡터 (item과 1:1, 모델 교체 대비 분리 권장)
```
item_id         bigint FK -> catalog_items
embedding       vector(512)     -- pgvector
model_version   text            -- 예: fashionclip-v2  (재색인 추적 필수)
created_at      timestamptz
-- 인덱스: HNSW (vector_cosine_ops)
```

> **왜 임베딩을 별도 테이블로?** 모델 버전을 바꾸면 전체 재임베딩해야 하는데, 분리해두면 신·구 버전을 병행 색인/롤백하기 쉬움.
> (규모 작으면 `catalog_items`에 embedding 컬럼 직접 둬도 됨 — P0 단순화.)

## 2-5. 벡터 인덱스: HNSW vs IVFFlat
| 인덱스 | 검색속도 | 메모리 | 빌드 | 적합 |
|---|---|---|---|---|
| **HNSW** | 빠름 | 높음 | 느림 | **읽기 위주 검색 → 우리 케이스 ⭐** |
| IVFFlat | 보통 | 낮음 | 학습 필요(lists 튜닝) | 대용량·메모리 제약 |

- **권장: HNSW** (`vector_cosine_ops`). 검색 지연이 중요한 이미지 검색에 적합.
- 파라미터(`m`, `ef_construction`, `ef_search`)는 카탈로그 규모 보고 튜닝.

## 2-6. 검색 쿼리 (개념)
```sql
-- 쿼리 사진을 임베딩한 벡터 :q 로 최근접 20개
SELECT ci.id, ci.title, ci.brand, ci.image_s3_key,
       1 - (ce.embedding <=> :q) AS similarity     -- <=> : cosine distance
FROM catalog_embeddings ce
JOIN catalog_items ci ON ci.id = ce.item_id
WHERE ci.status = 'active'
  AND ce.model_version = :model_ver
  -- (선택) 하이브리드 필터: AND ci.category = :cat AND ci.price <= :max
ORDER BY ce.embedding <=> :q          -- ANN 정렬
LIMIT 20;
```
- **하이브리드 검색**: 벡터 유사도 + 메타 필터(카테고리·가격대) 병행하면 품질↑.

## 2-7. 크롤링 파이프라인 (DBA 관점 = 색인 배치)
```
크롤 잡 → HTML 파싱(상품 메타) → 이미지 다운로드 → S3 업로드
       → image_hash 중복체크 → 임베딩 생성(배치, GPU) → pgvector upsert
```
- **중복 방지**: `source_url UNIQUE` + `image_hash`(동일 이미지 재수집 차단)
- **증분 크롤링**: 이미 있는 url 스킵, 신규만 임베딩
- **재색인 정책**: 임베딩 모델 버전 바뀌면 → 전체 재임베딩 (그래서 `model_version` 컬럼 필수)
- **stale 관리**: 원본 삭제/품절 감지 시 `status='stale'` 처리

## 2-8. ⚠️ 저작권·법적 체크 (크롤링 필수 확인)
- **타사 상품 이미지 크롤링은 저작권·이용약관 이슈**가 있음. robots.txt·약관 확인 필요.
- 데모/해커톤용이면: **원본 재배포 최소화**(썸네일+출처링크), 또는 **공개 데이터셋/합성 이미지**로 카탈로그 구성 검토.
- CLAUDE.md 규칙(데모 데이터는 합성 권장)과도 연결 — 팀·멘토와 사전 확인 권장.

## 2-9. 성능·운영 고려
- 임베딩 생성은 **배치·GPU**로 (건별 실시간 X)
- 검색 지연 목표: 카탈로그 수만 건 기준 HNSW로 수십 ms 내
- 쿼리 이미지 임베딩(온라인)은 모델 서빙 필요 → **AI 담당과 협의**(모델 서버 공유)
- 카탈로그 규모 커지면 인덱스 파라미터·파티셔닝 재검토

---
---

# Part 3. 통합 작업 체크리스트 & 열린 질문

## 3-1. 작업 체크리스트

### P0 (DBA 코어)
- [ ] ERD 확정 (users·broadcasts·products·reservations·orders·payment_events·stt_transcripts·ai_extractions·chat_messages)
- [ ] 선점 락 이중화 (Redis SET NX PX + orders/reservations 부분유니크)
- [ ] 선점 만료 스윕 잡 (expires_at + 주기 배치)
- [ ] 멱등성 payment_events + UNIQUE
- [ ] 금액 bigint / 시각 timestamptz 표준
- [ ] Redis 키 스키마 (락·STT버퍼·시청자수·pubsub)
- [ ] STT 청크 → Redis버퍼 → 트리거시 stt_transcripts 영속화 규칙
- [ ] 상품 상태 스냅샷 조회 API용 인덱스

### 이미지 검색 (내 신규 담당)
- [ ] pgvector 확장 설치 (P0 스키마 단계에서 미리 결정 — 마이그레이션 회피)
- [ ] 임베딩 모델 확정 (권장: FashionCLIP) + 차원·정규화 규약
- [ ] `catalog_items` / `catalog_embeddings` 테이블 + HNSW 인덱스
- [ ] 크롤링 배치 파이프라인 (크롤 → S3 → 임베딩 → upsert)
- [ ] 중복 방지 (source_url UNIQUE + image_hash)
- [ ] 검색 쿼리 (ANN + 하이브리드 필터)
- [ ] 쿼리 이미지 임베딩 서빙 경로 (AI 담당과 모델 공유 협의)
- [ ] 저작권·크롤링 대상 사전 확인

### P1 이후
- [ ] seller_profiles·개인정보 암호화, shipments·settlements
- [ ] 채팅 파티셔닝, 금칙어 사후삭제
- [ ] 임베딩 model_version 재색인 자동화
- [ ] 검색 품질 평가셋 (정성 평가)

## 3-2. 팀 확정 필요한 열린 질문
| # | 질문 | 영향 |
|---|---|---|
| 1 | 이미지 검색 **대상 = 크롤링 카탈로그 vs 우리 플랫폼 상품**? | catalog vs products 통합 여부 |
| 2 | 크롤링 대상 사이트 & **저작권 처리 방침**? | 법적 리스크·데이터 소스 |
| 3 | 임베딩 모델 = FashionCLIP 확정? | 벡터 차원·인덱스·서빙 |
| 4 | 카탈로그 예상 규모 & 갱신 주기? | 인덱스 파라미터·배치 스케줄 |
| 5 | pgvector로 갈까 vs 별도 벡터DB? (권장: pgvector) | 인프라 |
| 6 | 쿼리 이미지 임베딩을 누가 서빙? (AI 담당?) | 역할 경계 |
| 7 | 상품 attributes = JSONB vs 정규 컬럼? | products 스키마 |
| 8 | 트리거 시 자를 발화 윈도우 N초? | STT 영속화 |
| 9 | PK = bigserial vs uuid? | 전 테이블 |

## 3-3. 역할 경계 메모
- **DBA + 이미지검색 = 나**: DB 스키마·정합성, Redis 구조, pgvector 벡터검색, 크롤링 색인 파이프라인
- **AI 담당**: LiveKit Agent, STT, LLM 프롬프트/추출, (이미지 검색의) 쿼리 임베딩 모델 서빙
- **접점**: ①AI 출력 JSON ↔ ai_extractions 저장 스키마 ②이미지 임베딩 모델 공유(색인은 나, 서빙 협의)
