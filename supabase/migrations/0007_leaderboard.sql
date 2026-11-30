-- All-time highest and lowest game totals, one board per location filter,
-- round count and scoring mode. Rooms (and their games) are purged after
-- 24 hours, so finished results are copied here rather than queried live.
-- Only players who guessed in every round are recorded, so someone who
-- left mid-game doesn't take the lowest spot.

create table leaderboard_entries (
  id uuid primary key default gen_random_uuid(),
  game_id uuid not null,
  location_filter text,
  round_count int not null,
  scoring_mode text not null,
  player_name text not null,
  score int not null,
  created_at timestamptz not null default now(),
  unique (game_id, player_name)
);

create index leaderboard_board_idx
  on leaderboard_entries (coalesce(location_filter, ''), round_count, scoring_mode, score);

-- Served through the API, so service-role only.
alter table leaderboard_entries enable row level security;

create function record_leaderboard(p_game_id uuid)
returns void language sql as $$
  insert into leaderboard_entries (game_id, location_filter, round_count, scoring_mode, player_name, score, created_at)
  select g.id, g.location_filter, g.round_count, g.scoring_mode, p.name, gp.total_score, coalesce(g.ended_at, now())
  from games g
  join game_players gp on gp.game_id = g.id
  join players p on p.id = gp.player_id
  where g.id = p_game_id
    and (select count(*) from guesses gu join rounds r on r.id = gu.round_id
         where r.game_id = g.id and gu.player_id = gp.player_id) = g.round_count
  on conflict do nothing;
$$;

create function games_record_leaderboard()
returns trigger language plpgsql as $$
begin
  perform record_leaderboard(new.id);
  return new;
end;
$$;

create trigger games_record_leaderboard
  after update of status on games
  for each row
  when (new.status = 'finished' and old.status <> 'finished')
  execute function games_record_leaderboard();

-- Games finished before this migration that haven't been purged yet.
select record_leaderboard(id) from games where status = 'finished';

revoke execute on function record_leaderboard(uuid) from public, anon, authenticated;
grant execute on function record_leaderboard(uuid) to service_role;
