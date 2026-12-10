-- 냠냠 알러지 노트 — Supabase 데이터베이스 설정
-- 예전 버전을 이미 실행했어도 이 파일 전체를 다시 실행하면 새 기능(기록 달력 메모·사진)이 추가돼요.
-- Supabase 대시보드 > SQL Editor 에 전체를 붙여넣고 Run 을 누르세요. 여러 번 실행해도 안전해요.
--
-- 보안 방식: '링크가 곧 열쇠'
--  · 표(테이블)는 바깥에서 직접 읽거나 쓸 수 없게 잠가요(RLS 켜고 정책 없음).
--  · 웹앱은 아래 함수들만 부를 수 있고, 함수는 아기 ID(20자리 무작위)를 아는 경우에만 그 아기의 기록을 보여줘요.
--  · 그래서 링크를 아는 사람만 그 아기 기록을 보고 고칠 수 있어요. 링크는 가족에게만 공유하세요.

create table if not exists public.babies (
  id          text primary key check (id ~ '^[a-z0-9]{16,40}$'),
  name        text not null check (char_length(name) between 1 and 40),
  av          text not null default 'bunny' check (char_length(av) <= 20),
  birth       date,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);

create table if not exists public.records (
  baby_id     text not null references public.babies(id) on delete cascade,
  food_id     text not null check (food_id ~ '^[a-z0-9]{1,20}$'),
  st          text not null check (st in ('none','ok','watch','alg')),
  first_date  date,
  sym         text[] not null default '{}',
  note        text check (char_length(note) <= 1000),
  updated_at  timestamptz not null default now(),
  primary key (baby_id, food_id)
);

create table if not exists public.custom_foods (
  baby_id     text not null references public.babies(id) on delete cascade,
  food_id     text not null check (food_id ~ '^c[a-z0-9]{4,19}$'),
  data        jsonb not null check (pg_column_size(data) < 4000),
  updated_at  timestamptz not null default now(),
  primary key (baby_id, food_id)
);

alter table public.babies       enable row level security;
alter table public.records      enable row level security;
alter table public.custom_foods enable row level security;
revoke all on public.babies, public.records, public.custom_foods from anon, authenticated;

-- 아기 만들기
create or replace function public.create_baby(p_id text, p_name text, p_av text, p_birth date)
returns void language plpgsql security definer set search_path = public as $$
begin
  insert into babies(id, name, av, birth) values (p_id, trim(p_name), p_av, p_birth);
end $$;

-- 프로필 수정
create or replace function public.update_baby(p_id text, p_name text, p_av text, p_birth date)
returns void language plpgsql security definer set search_path = public as $$
begin
  update babies set name = trim(p_name), av = p_av, birth = p_birth, updated_at = now() where id = p_id;
  if not found then raise exception 'baby not found'; end if;
end $$;

-- 식재료 기록 저장 (내용이 비면 지움)
create or replace function public.save_record(p_id text, p_food text, p_st text, p_date date, p_sym text[], p_note text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from babies where id = p_id) then raise exception 'baby not found'; end if;
  if p_st = 'none' and coalesce(p_note, '') = '' and coalesce(array_length(p_sym, 1), 0) = 0 then
    delete from records where baby_id = p_id and food_id = p_food;
  else
    insert into records(baby_id, food_id, st, first_date, sym, note, updated_at)
    values (p_id, p_food, p_st, p_date, coalesce(p_sym, '{}'), p_note, now())
    on conflict (baby_id, food_id) do update
      set st = excluded.st, first_date = excluded.first_date, sym = excluded.sym,
          note = excluded.note, updated_at = now();
  end if;
end $$;

-- 직접 추가한 식재료 저장 / 삭제 (아기당 최대 200개)
create or replace function public.save_food(p_id text, p_food text, p_data jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from babies where id = p_id) then raise exception 'baby not found'; end if;
  if (select count(*) from custom_foods where baby_id = p_id and food_id <> p_food) >= 200 then
    raise exception 'too many foods';
  end if;
  insert into custom_foods(baby_id, food_id, data, updated_at) values (p_id, p_food, p_data, now())
  on conflict (baby_id, food_id) do update set data = excluded.data, updated_at = now();
end $$;

create or replace function public.delete_food(p_id text, p_food text)
returns void language plpgsql security definer set search_path = public as $$
begin
  delete from custom_foods where baby_id = p_id and food_id = p_food;
  delete from records where baby_id = p_id and food_id = p_food;
end $$;

-- ===== 하루 메모 (기록 달력) =====
create table if not exists public.day_notes (
  baby_id     text not null references public.babies(id) on delete cascade,
  day         date not null,
  note        text not null check (char_length(note) between 1 and 500),
  updated_at  timestamptz not null default now(),
  primary key (baby_id, day)
);

-- ===== 반응 사진 (작게 줄인 JPEG를 글자로 저장) =====
create table if not exists public.photos (
  baby_id     text not null references public.babies(id) on delete cascade,
  photo_id    text not null check (photo_id ~ '^p[a-z0-9]{4,19}$'),
  food_id     text not null check (food_id ~ '^[a-z0-9]{1,20}$'),
  day         date,
  data        text not null check (char_length(data) < 400000 and data like 'data:image/jpeg;base64,%'),
  created_at  timestamptz not null default now(),
  primary key (baby_id, photo_id)
);

alter table public.day_notes enable row level security;
alter table public.photos enable row level security;
revoke all on public.day_notes, public.photos from anon, authenticated;

create or replace function public.save_note(p_id text, p_day date, p_note text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from babies where id = p_id) then raise exception 'baby not found'; end if;
  if coalesce(trim(p_note), '') = '' then
    delete from day_notes where baby_id = p_id and day = p_day;
  else
    insert into day_notes(baby_id, day, note, updated_at) values (p_id, p_day, trim(p_note), now())
    on conflict (baby_id, day) do update set note = excluded.note, updated_at = now();
  end if;
end $$;

create or replace function public.add_photo(p_id text, p_photo text, p_food text, p_day date, p_data text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from babies where id = p_id) then raise exception 'baby not found'; end if;
  if (select count(*) from photos where baby_id = p_id) >= 60 then raise exception 'too many photos'; end if;
  insert into photos(baby_id, photo_id, food_id, day, data) values (p_id, p_photo, p_food, p_day, p_data);
end $$;

create or replace function public.get_photo(p_id text, p_photo text)
returns text language sql stable security definer set search_path = public as $$
  select data from photos where baby_id = p_id and photo_id = p_photo;
$$;

create or replace function public.delete_photo(p_id text, p_photo text)
returns void language sql security definer set search_path = public as $$
  delete from photos where baby_id = p_id and photo_id = p_photo;
$$;

-- 아기 정보 불러오기 (메모·사진 목록 포함으로 다시 정의)
create or replace function public.get_baby(p_id text)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'baby', jsonb_build_object('name', b.name, 'av', b.av, 'birth', b.birth,
                               'created', (b.created_at at time zone 'Asia/Seoul')::date),
    'records', coalesce((
      select jsonb_object_agg(r.food_id, jsonb_build_object(
        'st', r.st, 'date', r.first_date, 'sym', to_jsonb(r.sym), 'note', r.note,
        'up', (r.updated_at at time zone 'Asia/Seoul')::date))
      from records r where r.baby_id = b.id), '{}'::jsonb),
    'foods', coalesce((
      select jsonb_object_agg(f.food_id, f.data) from custom_foods f where f.baby_id = b.id), '{}'::jsonb),
    'notes', coalesce((
      select jsonb_object_agg(n.day, n.note) from day_notes n where n.baby_id = b.id), '{}'::jsonb),
    'photos', coalesce((
      select jsonb_object_agg(p.photo_id, jsonb_build_object('food', p.food_id, 'day', p.day))
      from photos p where p.baby_id = b.id), '{}'::jsonb)
  )
  from babies b where b.id = p_id
$$;

-- 웹앱(로그인 없는 방문자)이 위 함수만 부를 수 있게
revoke execute on function public.create_baby(text,text,text,date), public.get_baby(text),
  public.update_baby(text,text,text,date), public.save_record(text,text,text,date,text[],text),
  public.save_food(text,text,jsonb), public.delete_food(text,text),
  public.save_note(text,date,text),
  public.add_photo(text,text,text,date,text), public.get_photo(text,text), public.delete_photo(text,text) from public;
grant execute on function public.create_baby(text,text,text,date), public.get_baby(text),
  public.update_baby(text,text,text,date), public.save_record(text,text,text,date,text[],text),
  public.save_food(text,text,jsonb), public.delete_food(text,text),
  public.save_note(text,date,text),
  public.add_photo(text,text,text,date,text), public.get_photo(text,text), public.delete_photo(text,text) to anon, authenticated;
