-- Exécuter dans le SQL Editor d'un projet Supabase.
create table if not exists public.course_noel_scores (
  room text not null, year integer not null, player integer not null,
  day integer not null, score integer not null,
  primary key (room, year, player, day)
);
create table if not exists public.course_noel_challenges (
  room text not null, year integer not null, id text not null,
  payload jsonb not null, created_at timestamptz not null default now(),
  primary key (room, year, id)
);
alter table public.course_noel_scores enable row level security;
alter table public.course_noel_challenges enable row level security;
revoke all on public.course_noel_scores, public.course_noel_challenges from anon, authenticated;

create or replace function public.course_noel(
  p_room text, p_year integer, p_action text, p_data jsonb
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  today date := (now() at time zone 'Europe/Paris')::date;
  game_day integer;
  game_player integer;
  game_score integer;
  recipient integer;
begin
  if p_room is null or p_room !~ '^[A-Za-z0-9_-]{20,128}$'
    or p_year is distinct from extract(year from today)::integer then
    raise exception 'Calendrier ou code famille invalide';
  end if;

  if p_action in ('score', 'challenge') then
    game_day := (p_data->>'day')::integer;
    game_player := coalesce(p_data->>'player', p_data->>'from')::integer;
    game_score := coalesce(p_data->>'score', p_data->>'target')::integer;
    if extract(month from today) <> 12
      or not coalesce(game_day between 1 and least(24, extract(day from today)::integer)
      and game_player between 0 and 6 and game_score between -250 and 250, false) then
      raise exception 'Partie invalide';
    end if;
    if p_action = 'score' then
      insert into public.course_noel_scores as s values (p_room,p_year,game_player,game_day,game_score)
      on conflict (room,year,player,day) do update set score = greatest(s.score,excluded.score);
    else
      recipient := (p_data->>'to')::integer;
      if not coalesce(recipient between 0 and 6 and recipient <> game_player
        and length(p_data->>'id') between 1 and 80, false) then
        raise exception 'Défi invalide';
      end if;
      insert into public.course_noel_challenges (room,year,id,payload)
      values (p_room,p_year,p_data->>'id',jsonb_build_object('id',p_data->>'id',
        'year',p_year,'day',game_day,'from',game_player,'to',recipient,'target',game_score))
      on conflict (room,year,id) do nothing;
    end if;
  elsif p_action is distinct from 'read' then
    raise exception 'Action invalide';
  end if;

  return jsonb_build_object(
    'scores', coalesce((select jsonb_object_agg(player::text||'-'||day::text,score)
      from public.course_noel_scores where room=p_room and year=p_year),'{}'::jsonb),
    'challenges', coalesce((select jsonb_agg(payload order by created_at desc)
      from (select payload,created_at from public.course_noel_challenges
        where room=p_room and year=p_year order by created_at desc limit 200) recent),'[]'::jsonb));
end;
$$;
revoke all on function public.course_noel(text,integer,text,jsonb) from public;
grant execute on function public.course_noel(text,integer,text,jsonb) to anon;
