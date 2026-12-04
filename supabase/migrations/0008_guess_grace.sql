-- Same as 0004's, but a timed-out round stays open through the guess grace
-- window (GUESS_GRACE_MS in src/lib/game.ts), so a pin auto-submitted at
-- zero isn't beaten by other clients' ticks or guesses.
create or replace function finish_round_if_done(p_round_id uuid)
returns boolean language plpgsql as $$
declare
  r rounds;
  g games;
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
