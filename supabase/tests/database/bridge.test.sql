-- Bridging gaps inside one hike (migration 1400). Run with: npm run db:test
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;

select plan(10);

-- Fake tracks cut from Toronto's line (50.3 km), km 5 to km 10, as points
-- every 25 m. "Shift" moves the points between two km marks east, the way
-- a reroute pulls a real track away from an out-of-date line.
create temp table pts as
  select i, st_transform(st_lineinterpolatepoint(l.geom_m, (5 + i * 0.025) / 50.3), 4326) as g,
         5 + i * 0.025 as km
  from section_lines l, generate_series(0, 200) as i
  where l.section_id = 3;

create function pg_temp.track(shift_from numeric, shift_to numeric, shift_deg double precision)
returns table (lats double precision[], lons double precision[])
language sql as $$
  select array_agg(st_y(g) order by i),
         array_agg(st_x(g) + case when km > shift_from and km < shift_to then shift_deg else 0 end order by i)
  from pts
$$;

-- A track with the points between two km marks left out entirely.
create function pg_temp.track_without(skip_from numeric, skip_to numeric)
returns table (lats double precision[], lons double precision[])
language sql as $$
  select array_agg(st_y(g) order by i), array_agg(st_x(g) order by i)
  from pts where km <= skip_from or km >= skip_to
$$;

create temp table detour as select * from pg_temp.track(7, 8, 0.005);     -- ~400 m east
create temp table far_detour as select * from pg_temp.track(7, 8, 0.025); -- ~2 km east
create temp table jump as select * from pg_temp.track_without(6.5, 8.5);  -- 2 km with no points
grant select on detour, far_detour, jump to authenticated;

-- A reroute: the track leaves the line for 1 km and comes back.
select is((select count(*) from match_track((select lats from detour), (select lons from detour)))::int,
  1, 'A 400 m detour inside one hike is bridged into one range');
select ok((select abs(km_from - 5) < 0.15 and abs(km_to - 10) < 0.15
           from match_track((select lats from detour), (select lons from detour))),
  'and the range still runs from km 5 to km 10');

-- Too far away to be the same trail.
select is((select count(*) from match_track((select lats from far_detour), (select lons from far_detour)))::int,
  2, 'A detour 2 km from the line is not bridged');

-- A paused recording or a drive: no telling what happened in between.
select is((select count(*) from match_track((select lats from jump), (select lons from jump)))::int,
  2, 'A gap where the recording jumps is not bridged');

-- Re-matching a hike that's already in the log.
insert into auth.users (id, email, raw_user_meta_data) values
  ('aaaaaaaa-0000-0000-0000-000000000001', 'alice@test.local', '{}'),
  ('bbbbbbbb-0000-0000-0000-000000000002', 'bob@test.local', '{}');

set local role authenticated;
set local request.jwt.claims = '{"sub": "aaaaaaaa-0000-0000-0000-000000000001", "role": "authenticated"}';

-- Saved the old way: two ranges with a hole at km 7 to 8.
select import_track('Old import', '2026-06-01', 5.0, false, 'strava', '12345',
  (select lats from far_detour), (select lons from far_detour));
update hikes set notes = 'Muddy', hiked_with = 'Andra' where external_id = '12345';

select is((select count(*) from hike_segments g join hikes h on h.id = g.hike_id where h.external_id = '12345')::int,
  2, 'Before: the hike has two ranges');

select lives_ok(
  $$ select rematch_hike((select id from hikes where external_id = '12345'),
       (select lats from detour), (select lons from detour)) $$,
  'Alice can re-match her hike');

select is((select count(*) from hike_segments g join hikes h on h.id = g.hike_id where h.external_id = '12345')::int,
  1, 'After: one range');

select results_eq(
  $$ select name, notes, hiked_with from hikes where external_id = '12345' $$,
  $$ values ('Old import'::text, 'Muddy'::text, 'Andra'::text) $$,
  'Re-matching keeps the name and details');

-- Bob can't touch Alice's hike.
set local request.jwt.claims = '{"sub": "bbbbbbbb-0000-0000-0000-000000000002", "role": "authenticated"}';
select throws_ok(
  $$ select rematch_hike((select h.id from hikes h where h.external_id = '12345'),
       (select lats from detour), (select lons from detour)) $$,
  'P0001', 'The hike to update was not found.',
  'Someone else''s hike is not found');

reset role;
select is((select count(*) from hike_segments g join hikes h on h.id = g.hike_id where h.external_id = '12345')::int,
  1, 'and it was left as it was');

select * from finish();
rollback;
