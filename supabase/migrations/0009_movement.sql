-- "free": normal Street View. "no-move": the panorama is frozen, with no
-- moving, panning or zooming (see MOVEMENT_MODES in src/lib/rules.ts).
-- Games keep their own copy so the leaderboard can tell them apart.

alter table rooms add column movement text not null default 'free'
  check (movement in ('free', 'no-move'));
alter table games add column movement text not null default 'free'
  check (movement in ('free', 'no-move'));
alter table leaderboard_entries add column movement text not null default 'free';

drop index leaderboard_board_idx;
create index leaderboard_board_idx
  on leaderboard_entries (coalesce(location_filter, ''), round_count, scoring_mode, movement, score);

create or replace function start_game(
  p_room_code text, p_player_id uuid, p_token text,
  p_locations jsonb, p_location_filter text, p_map_size_m float8
) returns jsonb language plpgsql as $$
declare
  v_player players;
  v_room rooms;
  v_game_id uuid;
begin
  select * into v_player from auth_player(p_room_code, p_player_id, p_token);
  if not found or not v_player.is_host then
    return jsonb_build_object('error', 'Only the host can start the game', 'status', 403);
  end if;
  -- Locked, so a double-click or a second host tab can't start two games.
  select * into v_room from rooms where code = p_room_code for update;
  if v_room.status <> 'lobby' then
    return jsonb_build_object('error', 'The game has already started', 'status', 409);
  end if;
  if jsonb_array_length(p_locations) < 1 then
    return jsonb_build_object('error', 'No locations to play', 'status', 400);
  end if;

  insert into games (room_code, round_count, round_time_seconds, location_filter, map_size_m, scoring_mode, movement)
  values (
    p_room_code, jsonb_array_length(p_locations), v_room.round_time_seconds, p_location_filter, p_map_size_m,
    -- On a single-country map every guess would score 5000.
    case when p_location_filter like 'country:%' then 'distance' else v_room.scoring_mode end,
    v_room.movement
  )
  returning id into v_game_id;

  insert into game_locations (game_id, round_number, lat, lng, pano_id, country)
  select v_game_id, t.idx, (t.loc ->> 'lat')::float8, (t.loc ->> 'lng')::float8, t.loc ->> 'panoId', t.loc ->> 'country'
  from jsonb_array_elements(p_locations) with ordinality as t(loc, idx);

  insert into game_players (game_id, player_id)
  select v_game_id, id from players where room_code = p_room_code;
  perform insert_round(v_game_id, 1);
  update rooms set status = 'playing' where code = p_room_code;
  return jsonb_build_object('ok', true, 'gameId', v_game_id);
end;
$$;

create or replace function record_leaderboard(p_game_id uuid)
returns void language sql as $$
  insert into leaderboard_entries (game_id, location_filter, round_count, scoring_mode, movement, player_name, score, created_at)
  select g.id, g.location_filter, g.round_count, g.scoring_mode, g.movement, p.name, gp.total_score, coalesce(g.ended_at, now())
  from games g
  join game_players gp on gp.game_id = g.id
  join players p on p.id = gp.player_id
  where g.id = p_game_id
    and (select count(*) from guesses gu join rounds r on r.id = gu.round_id
         where r.game_id = g.id and gu.player_id = gp.player_id) = g.round_count
  on conflict do nothing;
$$;
