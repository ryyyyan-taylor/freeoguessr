import { NextResponse } from "next/server";
import { supabaseAdmin } from "@/lib/supabase/server";
import { withErrorHandling } from "@/lib/api-route";
import { GUESS_GRACE_MS, rpcError } from "@/lib/game";
import { locateGuess } from "@/lib/borders";

// Saves a placed but unsubmitted pin; it becomes the player's guess if the
// round ends without one.
export const POST = withErrorHandling(async (request: Request, { params }: { params: Promise<{ code: string }> }) => {
  const { code } = await params;
  const { playerId, token, lat, lng } = await request.json();
  if (typeof lat !== "number" || typeof lng !== "number" || Math.abs(lat) > 90 || Math.abs(lng) > 180) {
    return NextResponse.json({ error: "Invalid pin" }, { status: 400 });
  }

  const located = locateGuess(lat, lng);
  const { data, error } = await supabaseAdmin().rpc("save_draft_pin", {
    p_room_code: code.toUpperCase(),
    p_player_id: playerId,
    p_token: token,
    p_lat: lat,
    p_lng: lng,
    p_grace_ms: GUESS_GRACE_MS,
    p_guess_country: located.country,
    p_country_distances: located.distances,
  });
  if (error) throw error;
  return rpcError(data) ?? NextResponse.json({ ok: true });
});
