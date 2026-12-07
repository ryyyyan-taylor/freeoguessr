import { NextResponse } from "next/server";
import { supabaseAdmin } from "@/lib/supabase/server";
import { withErrorHandling } from "@/lib/api-route";
import { isValidFilter, parseFilter } from "@/lib/regions";
import { isMovement, SCORING_MODES } from "@/lib/rules";

const BOARD_SIZE = 5;

export const GET = withErrorHandling(async (request: Request) => {
  const { searchParams } = new URL(request.url);
  const filter = searchParams.get("filter") || null;
  const rounds = Number(searchParams.get("rounds"));
  const scoring = searchParams.get("scoring");
  const movement = searchParams.get("movement") ?? "free";
  if (
    !isValidFilter(filter) ||
    !Number.isInteger(rounds) ||
    !SCORING_MODES.includes(scoring ?? "") ||
    !isMovement(movement)
  ) {
    return NextResponse.json({ error: "Invalid leaderboard" }, { status: 400 });
  }
  // Single-country games are always scored by distance (see start_game).
  const scoringMode = parseFilter(filter)?.kind === "country" ? "distance" : scoring;

  const board = (ascending: boolean) => {
    const query = supabaseAdmin()
      .from("leaderboard_entries")
      .select("player_name, score, created_at")
      .eq("round_count", rounds)
      .eq("scoring_mode", scoringMode)
      .eq("movement", movement);
    return (filter ? query.eq("location_filter", filter) : query.is("location_filter", null))
      .order("score", { ascending })
      .order("created_at", { ascending: true })
      .limit(BOARD_SIZE);
  };
  const [highest, lowest] = await Promise.all([board(false), board(true)]);
  if (highest.error || lowest.error) throw highest.error ?? lowest.error;

  const toEntry = (row: { player_name: string; score: number; created_at: string }) => ({
    name: row.player_name,
    score: row.score,
    playedAt: row.created_at,
  });
  return NextResponse.json({ highest: highest.data.map(toEntry), lowest: lowest.data.map(toEntry) });
});
