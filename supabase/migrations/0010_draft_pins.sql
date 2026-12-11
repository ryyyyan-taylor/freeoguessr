-- Same clock as deadline_at, for client clock sync (src/lib/useServerClock.ts).
create function server_now() returns timestamptz language sql as $$ select clock_timestamp() $$;

-- Each player's latest unsubmitted pin, saved as they place it. When the
-- round ends, finish_round_if_done turns these into guesses, so a pin on
-- screen at zero counts even if its auto-submit never arrives.
create table draft_pins (
  round_id uuid not null references rounds(id) on delete cascade,
  player_id uuid not null references players(id) on delete cascade,
  lat double precision not null,
  lng double precision not null,
  guess_country text,
  country_distances jsonb not null,
  updated_at timestamptz not null default clock_timestamp(),
  primary key (round_id, player_id)
);
alter table draft_pins enable row level security;

-- Scoring and insert from 0004's submit_guess, shared with draft promotion.
create function record_guess(
  r rounds, g games, p_player_id uuid, p_lat float8, p_lng float8,
  p_guess_country text, p_country_distances jsonb
) returns boolean language plpgsql as $$
declare
  a round_answers;
  v_distance float8;
  v_country_distance float8;
  v_score int;
begin
  select * into a from round_answers where round_id = r.id;
  v_distance := haversine_m(p_lat, p_lng, a.lat, a.lng);
  v_country_distance := (p_country_distances ->> a.country)::float8;

  if g.scoring_mode = 'country' and v_country_distance is not null then
    v_score := case when v_country_distance = 0 then 5000
                    else score_for_distance(v_country_distance, g.map_size_m) end;
  else
    v_score := score_for_distance(v_distance, g.map_size_m);
  end if;

  insert into guesses (round_id, player_id, lat, lng, distance_m, score, guess_country, country_distance_m)
  values (r.id, p_player_id, p_lat, p_lng, v_distance, v_score, p_guess_country, v_country_distance)
  on conflict do nothing;
  if not found then
    return false;
  end if;

  update game_players set last_guessed_round = r.round_number
  where game_id = g.id and player_id = p_player_id;
  return true;
end;
$$;

create or replace function submit_guess(
  p_room_code text,
  p_player_id uuid,
  p_token text,
  p_lat float8,
  p_lng float8,
  p_grace_ms int,
  p_lock_seconds int,
  p_guess_country text,
  p_country_distances jsonb
) returns jsonb language plpgsql as $$
declare
  v_player players;
  g games;
  r rounds;
  v_count int;
begin
  select * into v_player from auth_player(p_room_code, p_player_id, p_token);
  if not found then
    return jsonb_build_object('error', 'Not authenticated', 'status', 403);
  end if;

  select * into g from games where room_code = p_room_code order by started_at desc limit 1;
  if not found or g.status <> 'active' then
    return jsonb_build_object('error', 'No round in progress', 'status', 409);
  end if;

  select * into r from rounds where game_id = g.id and round_number = g.current_round for update;
  if not found or r.status <> 'active' then
    return jsonb_build_object('error', 'No round in progress', 'status', 409);
  end if;
  if clock_timestamp() > r.deadline_at + make_interval(secs => p_grace_ms / 1000.0) then
    return jsonb_build_object('error', 'Time''s up', 'status', 409);
  end if;
  if not exists (select 1 from game_players where game_id = g.id and player_id = v_player.id) then
    return jsonb_build_object('error', 'You''re not in this game', 'status', 403);
  end if;

  if not record_guess(r, g, v_player.id, p_lat, p_lng, p_guess_country, p_country_distances) then
    return jsonb_build_object('error', 'You''ve already guessed this round', 'status', 409);
  end if;

  select count(*) into v_count from guesses where round_id = r.id;
  if v_count = 1 then
    update rounds
    set deadline_at = least(deadline_at, clock_timestamp() + make_interval(secs => p_lock_seconds))
    where id = r.id;
  end if;

  return jsonb_build_object('ok', true, 'finished', finish_round_if_done(r.id));
end;
$$;

-- Drafts don't cut the timer or count towards everyone having guessed.
create function save_draft_pin(
  p_room_code text,
  p_player_id uuid,
  p_token text,
  p_lat float8,
  p_lng float8,
  p_grace_ms int,
  p_guess_country text,
  p_country_distances jsonb
) returns jsonb language plpgsql as $$
declare
  v_player players;
  g games;
  r rounds;
begin
  select * into v_player from auth_player(p_room_code, p_player_id, p_token);
  if not found then
    return jsonb_build_object('error', 'Not authenticated', 'status', 403);
  end if;

  select * into g from games where room_code = p_room_code order by started_at desc limit 1;
  if not found or g.status <> 'active' then
    return jsonb_build_object('error', 'No round in progress', 'status', 409);
  end if;

  -- Shared lock, so a draft can't slip in after finish_round_if_done.
  select * into r from rounds where game_id = g.id and round_number = g.current_round for share;
  if not found or r.status <> 'active' then
    return jsonb_build_object('error', 'No round in progress', 'status', 409);
  end if;
  if clock_timestamp() > r.deadline_at + make_interval(secs => p_grace_ms / 1000.0) then
    return jsonb_build_object('error', 'Time''s up', 'status', 409);
  end if;
  if not exists (select 1 from game_players where game_id = g.id and player_id = v_player.id) then
    return jsonb_build_object('error', 'You''re not in this game', 'status', 403);
  end if;
  if exists (select 1 from guesses where round_id = r.id and player_id = v_player.id) then
    return jsonb_build_object('error', 'You''ve already guessed this round', 'status', 409);
  end if;

  insert into draft_pins (round_id, player_id, lat, lng, guess_country, country_distances)
  values (r.id, v_player.id, p_lat, p_lng, p_guess_country, p_country_distances)
  on conflict (round_id, player_id) do update
  set lat = excluded.lat, lng = excluded.lng, guess_country = excluded.guess_country,
      country_distances = excluded.country_distances, updated_at = clock_timestamp();
  return jsonb_build_object('ok', true);
end;
$$;

-- Same as 0008's, but promotes unsubmitted drafts to guesses before scoring.
create or replace function finish_round_if_done(p_round_id uuid)
returns boolean language plpgsql as $$
declare
  r rounds;
  g games;
  d draft_pins;
begin
  select * into r from rounds where id = p_round_id for update;
  if not found or r.status <> 'active' then
    return false;
  end if;
  select * into g from games where id = r.game_id;

  if clock_timestamp() < r.deadline_at + interval '1500 milliseconds'
     and (select count(*) from guesses where round_id = r.id)
         < (select count(*) from game_players where game_id = g.id) then
    return false;
  end if;

  for d in select * from draft_pins where round_id = r.id loop
    perform record_guess(r, g, d.player_id, d.lat, d.lng, d.guess_country, d.country_distances);
  end loop;
  delete from draft_pins where round_id = r.id;

  update rounds
  set status = 'finished', ended_at = clock_timestamp(),
      answer_lat = a.lat, answer_lng = a.lng, answer_country = a.country
  from round_answers a
  where rounds.id = r.id and a.round_id = r.id;

  update game_players gp
  set total_score = gp.total_score + gu.score
  from guesses gu
  where gu.round_id = r.id and gu.player_id = gp.player_id and gp.game_id = g.id;

  if r.round_number >= g.round_count then
    update games set status = 'finished', ended_at = clock_timestamp() where id = g.id;
  end if;
  return true;
end;
$$;
