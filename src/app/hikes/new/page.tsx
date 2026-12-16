import { createClient } from "@/lib/supabase/server";
import { PageShell } from "@/components/PageShell";
import { HikeForm } from "../HikeForm";
import { createHike } from "../actions";

const km = (v: string | undefined) => (v && /^\d{1,3}(\.\d{1,2})?$/.test(v) ? Number(v) : null);

export default async function NewHikePage({
  searchParams,
}: {
  searchParams: Promise<{ section?: string; from?: string; to?: string }>;
}) {
  const { section, from, to } = await searchParams;
  const supabase = await createClient();
  const { data: sections } = await supabase.from("sections").select("id, name, length_km").order("id");

  const sec = section && /^\d+$/.test(section) ? (sections ?? []).find((s) => s.id === Number(section)) : undefined;

  // "Mark as hiked" on a gap links here with the stretch filled in.
  const a = km(from);
  const b = km(to);
  const gap = sec && a !== null && b !== null && a < b && b <= Number(sec.length_km) ? { from: a, to: b } : undefined;

  return (
    <PageShell title={gap ? "Mark as hiked" : "Log a hike"} eyebrow="Hike log" tab="hikes">
      {gap && sec && (
        <p className="hint field-lede">
          {sec.name} km {gap.from.toFixed(1)} to {gap.to.toFixed(1)}. Add the date you hiked it. It goes in your log as
          logged by hand, so it&rsquo;s clear it didn&rsquo;t come from a GPS track.
        </p>
      )}
      <HikeForm
        action={createHike}
        sections={sections ?? []}
        initial={
          sec
            ? { section_id: sec.id, ...(gap ? { name: `${sec.name} km ${gap.from.toFixed(1)} to ${gap.to.toFixed(1)}` } : {}) }
            : undefined
        }
        initialKm={gap}
        showPlacement
        submitLabel="Save hike"
      />
    </PageShell>
  );
}
