-- 학원 계정 전체에서 새 리포트의 영역별 기본 학습 항목을 공유합니다.
-- 기존 학원/학생/리포트 행은 수정하지 않고 nullable JSONB 컬럼만 추가합니다.
alter table public.academies
  add column if not exists report_defaults jsonb;
