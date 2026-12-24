import { NextResponse } from "next/server";
import { createClient } from "@supabase/supabase-js";

// Always run the query. A cached answer would never reach the database.
export const dynamic = "force-dynamic";

/**
 * One tiny read of public reference data, called daily by the cron job in
 * vercel.json. Supabase pauses free projects after a week without activity,
 * which takes sign-in and saved hikes down with it.
 */
export async function GET() {
  const supabase = createClient(
    process.env.NEXT_PUBLIC_SUPABASE_URL!,
    process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY!,
    { auth: { persistSession: false } },
  );
  const { error } = await supabase.from("sections").select("id").limit(1);
  const headers = { "Cache-Control": "no-store" };
  if (error) {
    console.error("keep-alive: database query failed", error.message);
    return NextResponse.json({ ok: false }, { status: 503, headers });
  }
  return NextResponse.json({ ok: true }, { headers });
}
