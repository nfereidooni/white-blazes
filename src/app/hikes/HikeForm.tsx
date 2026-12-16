"use client";

import Link from "next/link";
import { useActionState, useState } from "react";
import dynamic from "next/dynamic";
import type { HikeFormState } from "./actions";

// The map only loads in the browser, and only when "Map" is picked.
const MapPicker = dynamic(() => import("@/components/MapPicker").then((m) => m.MapPicker), {
  ssr: false,
  loading: () => <div className="map-box map-loading">Loading map…</div>,
});

type Section = { id: number; name: string; length_km: number };

export type HikeValues = {
  name: string;
  hiked_on: string;
  section_id: number | null;
  walked_km: number | null;
  is_club_hike: boolean;
  trail: "main" | "side";
  link: string | null;
  club_link: string | null;
  notes: string | null;
  hiked_with: string | null;
  hike_leader: string | null;
  start_point: string | null;
  end_point: string | null;
};

// Ways to say where a hike went. They all end up as km ranges in
// hike_segments, one per section, so a hike can cross section boundaries.
const BASE_PLACEMENTS = [
  { value: "map", label: "Pick on a map" },
  { value: "coords", label: "Paste coordinates" },
  { value: "km", label: "Enter km" },
  { value: "skip", label: "Skip for now" },
];

const HINTS: Record<string, string> = {
  keep: "",
  map: "",
  coords:
    "Paste where you started and finished. In Google or Apple Maps, press and hold a spot to copy its coordinates. If the hike crosses into another section, that's worked out for you.",
  km: "Km from the south end of the section, as in the guidebook. For a hike that crosses into another section, use the map or coordinates.",
  skip: "Saved as “needs placing”. It counts toward section km once you place it.",
};

// These placements work out the section(s) from the points themselves.
const BY_POINTS = new Set(["map", "coords"]);

export function HikeForm({
  action,
  sections,
  initial,
  showPlacement,
  currentPlacement,
  initialKm,
  submitLabel,
}: {
  action: (prev: HikeFormState, form: FormData) => Promise<HikeFormState>;
  sections: Section[];
  initial?: Partial<HikeValues>;
  showPlacement: boolean;
  /** e.g. "Iroquoia km 15.1 to 27.6". Set when editing a hike that's already placed. */
  currentPlacement?: string;
  /** A stretch to start from, for "Mark as hiked" on a gap. Opens on "Enter km". */
  initialKm?: { from: number; to: number };
  submitLabel: string;
}) {
  const [state, formAction, pending] = useActionState(action, {});
  const v = initial ?? {};
  const [trail, setTrail] = useState<"main" | "side">(v.trail ?? "main");
  const placements = currentPlacement ? [{ value: "keep", label: "Keep as is" }, ...BASE_PLACEMENTS] : BASE_PLACEMENTS;
  const [placement, setPlacement] = useState<string>(currentPlacement ? "keep" : initialKm ? "km" : "map");
  const [club, setClub] = useState(v.is_club_hike ?? false);
  const hasDetails = [v.walked_km, v.link, v.club_link, v.notes, v.hiked_with, v.start_point, v.end_point].some((x) => x != null && x !== "") ||
    !!v.is_club_hike ||
    v.trail === "side";

  const placing = showPlacement && trail === "main";
  const needsSection = !placing || !BY_POINTS.has(placement);

  return (
    <form action={formAction} className="hike-form">
      <div className="field">
        <label htmlFor="name">Hike name</label>
        <input id="name" name="name" required maxLength={200} defaultValue={v.name ?? ""} placeholder="Mono Cliffs loop" />
      </div>

      <div className="field-row">
        <div className="field">
          <label htmlFor="hiked_on">Date</label>
          <input id="hiked_on" name="hiked_on" type="date" required defaultValue={v.hiked_on ?? ""} />
        </div>
        {needsSection && (
          <div className="field">
            <label htmlFor="section_id">Section</label>
            <select id="section_id" name="section_id" required defaultValue={v.section_id ?? ""}>
              <option value="" disabled>
                Choose a section
              </option>
              {sections.map((s) => (
                <option key={s.id} value={s.id}>
                  {s.name}
                </option>
              ))}
            </select>
          </div>
        )}
      </div>

      {placing && (
        <fieldset className="field placement">
          <legend>Where on the trail?</legend>
          <p className="hint field-lede">This is how your km get counted. Choose one way to mark it:</p>
          <div className="segmented segmented-radio">
            {placements.map((p) => (
              <label key={p.value}>
                <input
                  type="radio"
                  name="placement"
                  value={p.value}
                  checked={placement === p.value}
                  onChange={() => setPlacement(p.value)}
                />
                {p.label}
              </label>
            ))}
          </div>
          {placement === "keep" && currentPlacement && <p className="hint">Currently {currentPlacement}.</p>}
          {HINTS[placement] && <p className="hint">{HINTS[placement]}</p>}

          {placement === "map" && <MapPicker initialSectionId={v.section_id ?? null} />}

          {placement === "coords" && (
            <div className="field-row keep">
              <div className="field">
                <label htmlFor="coords_start">Start</label>
                <input id="coords_start" name="coords_start" required inputMode="decimal" placeholder="43.2557, -79.8711" autoComplete="off" />
              </div>
              <div className="field">
                <label htmlFor="coords_end">End</label>
                <input id="coords_end" name="coords_end" required inputMode="decimal" placeholder="43.2401, -79.9512" autoComplete="off" />
              </div>
            </div>
          )}

          {placement === "km" && (
            <div className="field-row keep">
              <div className="field">
                <label htmlFor="km_from">From km</label>
                <input id="km_from" name="km_from" type="number" min="0" step="0.01" inputMode="decimal" required defaultValue={initialKm?.from ?? ""} />
              </div>
              <div className="field">
                <label htmlFor="km_to">To km</label>
                <input id="km_to" name="km_to" type="number" min="0" step="0.01" inputMode="decimal" required defaultValue={initialKm?.to ?? ""} />
              </div>
            </div>
          )}
        </fieldset>
      )}

      {showPlacement && trail === "side" && (
        <p className="hint">
          Side trail progress is coming soon. For now this hike goes in your log but doesn&rsquo;t count toward any km.
        </p>
      )}

      <details className="more" open={hasDetails}>
        <summary>More details</summary>
        <div className="more-body">
          <div className="field">
            <label htmlFor="walked_km">Distance walked (km)</label>
            <input id="walked_km" name="walked_km" type="number" min="0" step="0.1" inputMode="decimal" defaultValue={v.walked_km ?? ""} />
          </div>
          <fieldset className="field">
            <legend>Trail</legend>
            <label className="choice">
              <input type="radio" name="trail" value="main" checked={trail === "main"} onChange={() => setTrail("main")} /> Main
              trail (white blazes)
            </label>
            <label className="choice">
              <input type="radio" name="trail" value="side" checked={trail === "side"} onChange={() => setTrail("side")} /> Side
              trail (blue blazes)
            </label>
          </fieldset>
          <label className="choice">
            <input type="checkbox" name="is_club_hike" checked={club} onChange={(e) => setClub(e.target.checked)} /> This was a
            club hike
          </label>
          {club && (
            <div className="field-row">
              <div className="field">
                <label htmlFor="club_link">Club hike listing</label>
                <input
                  id="club_link"
                  name="club_link"
                  type="text"
                  inputMode="url"
                  maxLength={500}
                  defaultValue={v.club_link ?? ""}
                  placeholder="Link to the club's hike page"
                />
              </div>
              <div className="field">
                <label htmlFor="hike_leader">Hike leader</label>
                <input id="hike_leader" name="hike_leader" maxLength={100} defaultValue={v.hike_leader ?? ""} />
              </div>
            </div>
          )}

          <div className="field">
            <label htmlFor="link">Activity link</label>
            <input
              id="link"
              name="link"
              type="text"
              inputMode="url"
              autoComplete="url"
              maxLength={500}
              defaultValue={v.link ?? ""}
              placeholder="Strava, AllTrails, Garmin…"
            />
          </div>

          <div className="field">
            <label htmlFor="hiked_with">Hiked with</label>
            <input id="hiked_with" name="hiked_with" maxLength={200} defaultValue={v.hiked_with ?? ""} placeholder="Names, separated by commas" />
          </div>

          <fieldset className="field">
            <legend>Start and end points</legend>
            <p className="hint">Names like &ldquo;Kelso Conservation Area&rdquo;. Club badge logs usually ask for these.</p>
            <div className="field-row">
              <div className="field">
                <label htmlFor="start_point">Started at</label>
                <input id="start_point" name="start_point" maxLength={120} defaultValue={v.start_point ?? ""} />
              </div>
              <div className="field">
                <label htmlFor="end_point">Finished at</label>
                <input id="end_point" name="end_point" maxLength={120} defaultValue={v.end_point ?? ""} />
              </div>
            </div>
          </fieldset>

          <div className="field">
            <label htmlFor="notes">Notes</label>
            <textarea id="notes" name="notes" rows={4} maxLength={2000} defaultValue={v.notes ?? ""} />
            <p className="hint">Only you can see these.</p>
          </div>
        </div>
      </details>

      {state.error && (
        <p className="error" role="alert">
          {state.error}
        </p>
      )}

      <div className="actions">
        <button type="submit" className="primary" disabled={pending}>
          {pending ? "Saving…" : submitLabel}
        </button>
        <Link href="/" className="secondary">
          Cancel
        </Link>
      </div>
    </form>
  );
}
