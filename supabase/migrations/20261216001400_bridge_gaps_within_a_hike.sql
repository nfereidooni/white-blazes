-- Bridge gaps inside a single hike.
--
-- match_track (migration 0700) counts a stretch only where the track passed
-- within 50 m of the trail line. The line comes from OpenStreetMap, and where
-- the Bruce Trail has been rerouted OSM can still show the old route. A hiker
-- following the blazes then walks 300 to 600 m away from the line for a while
-- and comes back, and that stretch was dropped. Two people on different
-- phones lost exactly the same km (Iroquoia 48.5 to 50.9, 84.1 to 84.5,
-- Toronto 23.5 to 25.8), so the line was the problem, not GPS.
--
-- The fix: when one hike leaves the line and rejoins it further along the
-- same section, and the distance walked in between is about the length of
-- the stretch it skipped, count that stretch as hiked. All of these must hold:
--
--   * the two ends are in the same unbroken part of the track (no paused
--     recording or drive in between: those already split the track at 1 km)
--   * the gap is at most 15 km of trail
--   * the distance walked between the two ends fits the gap: at most 3 times
--     its length plus 1 km, and, for gaps over 300 m, at least half its
--     length (so a shortcut across a big loop doesn't count)
--   * the track never went more than 1 km from the trail line in between
--
-- Why so loose: with real tracks, a reroute can be shorter than the old line
-- (Toronto km 23.5 to 25.8: 1.5 km walked for 2.2 km of line) or much longer
-- (Iroquoia km 49.7 to 50.9: 3.3 km walked for 1.2 km of line), and a small
-- kink in the line can be skipped with no distance walked at all.
--
-- The trade-off: a side trail that leaves the main trail and rejoins it up
-- to a few km further on, staying within 1 km, gets credited with the main
-- trail it skipped. A recording that jumps (paused, or GPS lost signal) is
-- still never bridged, since there's no telling a drive from a walk.
--
-- Gaps between two different hikes are still left alone: that's what the
-- per-person gap setting (migration 0600) and "mark as hiked" are for.
--
-- Same name, arguments and result as before, so import_track and the
-- preview pick it up without changes.

create or replace function public.match_track(lats double precision[], lons double precision[])
returns table (section_id smallint, km_from numeric, km_to numeric)
language sql
stable
set search_path = ''
as $$
  with pts as (
    select t.ord,
           extensions.st_transform(extensions.st_setsrid(extensions.st_makepoint(t.lon, t.lat), 4326), 32617) as g
    from unnest(lats, lons) with ordinality as t(lat, lon, ord)
  ),
  steps_between as (
    select ord, g, extensions.st_distance(g, lag(g) over (order by ord)) as d
    from pts
  ),
  parts as (
    -- part: which unbroken piece of the track a point is in.
    -- walked_m: distance walked from the start, not counting jumps.
    select ord, g,
           sum(case when d > 1000 then 1 else 0 end) over (order by ord) as part,
           sum(case when d > 1000 then 0 else coalesce(d, 0) end) over (order by ord) as walked_m
    from steps_between
  ),
  track as (
    select extensions.st_collect(line) as g
    from (
      select extensions.st_makeline(array_agg(g order by ord)) as line
      from parts group by part having count(*) > 1
    ) x
  ),
  steps as (
    select l.section_id, s.length_km, l.geom_m,
           greatest(1, ceil(extensions.st_length(l.geom_m) / 25))::int as n
    from public.section_lines l
    join public.sections s on s.id = l.section_id
    cross join track
    where extensions.st_dwithin(l.geom_m, track.g, 50)
  ),
  samples as (
    select st.section_id, st.length_km, st.n, st.geom_m, i,
           extensions.st_lineinterpolatepoint(st.geom_m, i::double precision / st.n) as p
    from steps st, generate_series(0, st.n) as i
  ),
  covered as (
    select sm.section_id, sm.length_km, sm.n, sm.geom_m, sm.i, sm.p
    from samples sm, track
    where sm.p operator(extensions.&&) extensions.st_expand(track.g, 50)
      and extensions.st_dwithin(sm.p, track.g, 50)
  ),
  grouped as (
    select *, i - row_number() over (partition by section_id order by i) as grp
    from covered
  ),
  runs as (
    -- Unbroken stretches the track followed, in 25 m steps (as before).
    select section_id, max(length_km) as length_km, max(n) as n, min(i) as i0, max(i) as i1,
           (array_agg(p order by i))[1] as p0,
           (array_agg(p order by i desc))[1] as p1
    from grouped
    group by section_id, grp
    having max(i) - min(i) >= 3   -- at least 75 m: crossing the trail isn't hiking it
  ),
  ends as (
    -- Where on the track the hiker was at each end of each run.
    select r.*,
           (select p.ord from parts p order by p.g operator(extensions.<->) r.p0 limit 1) as ord0,
           (select p.ord from parts p order by p.g operator(extensions.<->) r.p1 limit 1) as ord1
    from runs r
  ),
  pairs as (
    -- Each run and the next one along the same section.
    select a.section_id, a.n, a.i1 as gap_from, b.i0 as gap_to,
           a.ord1 as ord_a, b.ord0 as ord_b
    from ends a
    join lateral (
      select e.i0, e.ord0 from ends e
      where e.section_id = a.section_id and e.i0 > a.i1
      order by e.i0 limit 1
    ) b on true
  ),
  bridged as (
    select pr.section_id, pr.gap_from, pr.gap_to
    from pairs pr
    join public.section_lines l on l.section_id = pr.section_id
    join parts pa on pa.ord = pr.ord_a
    join parts pb on pb.ord = pr.ord_b
    cross join lateral (
      select (pr.gap_to - pr.gap_from)::double precision / pr.n * extensions.st_length(l.geom_m) as gap_m,
             abs(pb.walked_m - pa.walked_m) as walked_m
    ) m
    where pa.part = pb.part
      and m.gap_m <= 15000
      and (m.gap_m <= 300 or m.walked_m >= 0.5 * m.gap_m)
      and m.walked_m <= 3 * m.gap_m + 1000
      and (
        select max(extensions.st_distance(p.g, l.geom_m))
        from parts p
        where p.ord between least(pr.ord_a, pr.ord_b) and greatest(pr.ord_a, pr.ord_b)
      ) <= 1000
  ),
  merged as (
    -- Runs plus bridged gaps, merged wherever they touch.
    select section_id, unnest(range_agg(int4range(i0, i1, '[]'))) as r
    from (
      select section_id, i0, i1 from runs
      union all
      select section_id, gap_from, gap_to from bridged
    ) x
    group by section_id
  )
  select m.section_id::smallint,
         round((lower(m.r))::numeric / r.n * r.length_km, 2),
         round((upper(m.r) - 1)::numeric / r.n * r.length_km, 2)
  from merged m
  join (select section_id, max(n) as n, max(length_km) as length_km from runs group by section_id) r
    on r.section_id = m.section_id
  order by 1, 2;
$$;

grant execute on function public.match_track(double precision[], double precision[]) to authenticated;


-- Re-match a hike that's already in your log.
--
-- The GPS track is never stored, so a fix to matching can't reach hikes
-- imported before it. Re-importing the same Strava archive or GPX file sends
-- the points again; this replaces only the hike's km ranges (and the section
-- and trail type that follow from them), keeping its name, date, notes and
-- every other detail. Runs as the caller, so RLS limits it to your own hikes.
create function public.rematch_hike(
  p_hike_id uuid,
  lats      double precision[],
  lons      double precision[]
)
returns void
language plpgsql
set search_path = ''
as $$
declare
  v_matched jsonb;
begin
  if (select auth.uid()) is null then
    raise exception 'Sign in to update hikes.';
  end if;

  perform 1 from public.hikes where id = p_hike_id;  -- RLS: only your own
  if not found then
    raise exception 'The hike to update was not found.';
  end if;

  select coalesce(jsonb_agg(m), '[]'::jsonb) into v_matched
  from public.match_track(lats, lons) m;

  delete from public.hike_segments where hike_id = p_hike_id;

  insert into public.hike_segments (hike_id, section_id, km)
  select p_hike_id, m.section_id, numrange(m.km_from, m.km_to)
  from jsonb_to_recordset(v_matched) as m(section_id smallint, km_from numeric, km_to numeric);

  update public.hikes
  set section_id = coalesce((v_matched -> 0 ->> 'section_id')::smallint, section_id),
      trail = case when jsonb_array_length(v_matched) > 0 then 'main' else 'side' end::public.trail_type
  where id = p_hike_id;
end;
$$;

grant execute on function public.rematch_hike(uuid, double precision[], double precision[]) to authenticated;
