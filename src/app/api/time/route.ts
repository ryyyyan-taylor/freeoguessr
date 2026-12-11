import { NextResponse } from "next/server";
import { supabaseAdmin } from "@/lib/supabase/server";
import { withErrorHandling } from "@/lib/api-route";

// The database clock, which deadlines are set by.
export const GET = withErrorHandling(async () => {
  const { data, error } = await supabaseAdmin().rpc("server_now");
  if (error) throw error;
  return NextResponse.json({ now: data });
});
