-- TAMAN MAS SECURITY — Supabase setup
-- Gunakan proyek Supabase TERPISAH dari ATTENDIX UMP agar data tidak tercampur.
create extension if not exists pgcrypto;

create table if not exists public.tmr_guard_profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null,
  nip text not null unique,
  phone text,
  role text not null default 'guard' check (role in ('guard','admin')),
  active boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.tmr_attendance (
  id uuid primary key default gen_random_uuid(),
  guard_id uuid not null references public.tmr_guard_profiles(id) on delete cascade,
  shift_date date not null,
  check_in_at timestamptz not null default now(),
  check_out_at timestamptz,
  check_in_photo text not null,
  check_out_photo text,
  check_in_lat double precision not null,
  check_in_lng double precision not null,
  check_in_accuracy double precision,
  check_out_lat double precision,
  check_out_lng double precision,
  check_out_accuracy double precision,
  notes text,
  checkout_notes text,
  created_at timestamptz not null default now(),
  unique(guard_id, shift_date)
);

create table if not exists public.tmr_checkpoints (
  id uuid primary key default gen_random_uuid(),
  guard_id uuid not null references public.tmr_guard_profiles(id) on delete cascade,
  shift_date date not null,
  checked_at timestamptz not null default now(),
  photo_path text not null,
  latitude double precision not null,
  longitude double precision not null,
  accuracy double precision,
  notes text,
  unique(guard_id, shift_date)
);

create table if not exists public.tmr_guard_requests (
  id uuid primary key default gen_random_uuid(),
  guard_id uuid not null references public.tmr_guard_profiles(id) on delete cascade,
  type text not null,
  start_date date not null,
  end_date date not null,
  reason text not null,
  attachment_path text,
  status text not null default 'Menunggu' check (status in ('Menunggu','Disetujui','Ditolak')),
  reviewed_by uuid references public.tmr_guard_profiles(id),
  reviewed_at timestamptz,
  created_at timestamptz not null default now(),
  check (end_date >= start_date)
);

create table if not exists public.tmr_incident_reports (
  id uuid primary key default gen_random_uuid(),
  guard_id uuid not null references public.tmr_guard_profiles(id) on delete cascade,
  shift_date date not null,
  category text not null,
  location_text text not null,
  description text not null,
  photo_path text not null,
  latitude double precision,
  longitude double precision,
  status text not null default 'Baru' check (status in ('Baru','Ditindaklanjuti','Selesai')),
  created_at timestamptz not null default now()
);

create table if not exists public.tmr_announcements (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  body text not null,
  category text not null default 'Informasi',
  created_by uuid references public.tmr_guard_profiles(id) on delete set null,
  created_at timestamptz not null default now()
);

create index if not exists tmr_attendance_shift_idx on public.tmr_attendance(shift_date desc);
create index if not exists tmr_reports_created_idx on public.tmr_incident_reports(created_at desc);
create index if not exists tmr_requests_created_idx on public.tmr_guard_requests(created_at desc);
create index if not exists tmr_announcements_created_idx on public.tmr_announcements(created_at desc);

-- Nomor induk petugas dibuat otomatis dan aman dari nomor ganda.
-- Format: TMR-TAHUN-NOMOR, contoh TMR-2026-01, TMR-2026-02, dst.
create table if not exists public.tmr_nip_counters (
  year_number integer primary key,
  last_number integer not null default 0
);

-- Profile otomatis dibuat ketika user mendaftar; NIP tidak diinput manual.
create or replace function public.tmr_handle_new_user()
returns trigger language plpgsql security definer set search_path=public as $$
declare
  v_name text;
  v_year integer;
  v_number integer;
  v_nip text;
begin
  v_name := trim(coalesce(new.raw_user_meta_data->>'full_name',''));
  if v_name = '' then
    raise exception 'Nama lengkap satpam wajib diisi.';
  end if;
  v_year := extract(year from (now() at time zone 'Asia/Jakarta'))::integer;
  insert into public.tmr_nip_counters(year_number,last_number)
  values(v_year,1)
  on conflict (year_number) do update
    set last_number = public.tmr_nip_counters.last_number + 1
  returning last_number into v_number;
  v_nip := 'TMR-' || v_year::text || '-' || lpad(v_number::text,2,'0');
  insert into public.tmr_guard_profiles(id,full_name,nip)
  values(new.id,v_name,v_nip);
  return new;
end $$;

drop trigger if exists tmr_on_auth_user_created on auth.users;
create trigger tmr_on_auth_user_created after insert on auth.users
for each row execute procedure public.tmr_handle_new_user();

create or replace function public.tmr_is_admin()
returns boolean language sql stable security definer set search_path=public as $$
 select exists(select 1 from public.tmr_guard_profiles where id=auth.uid() and role='admin' and active=true);
$$;
revoke all on function public.tmr_is_admin() from public;
grant execute on function public.tmr_is_admin() to authenticated;

-- Membuat pengumuman otomatis ketika laporan kejadian/pengajuan masuk.
create or replace function public.tmr_announce_report()
returns trigger language plpgsql security definer set search_path=public as $$
declare v_name text;
begin
 select full_name into v_name from public.tmr_guard_profiles where id=new.guard_id;
 insert into public.tmr_announcements(title,body,category,created_by)
 values('Laporan keamanan baru: '||new.category,
        coalesce(v_name,'Petugas')||' melaporkan kejadian di '||new.location_text||'. '||left(new.description,350),
        'Laporan Kejadian',new.guard_id);
 return new;
end $$;
drop trigger if exists tmr_report_announcement on public.tmr_incident_reports;
create trigger tmr_report_announcement after insert on public.tmr_incident_reports
for each row execute procedure public.tmr_announce_report();

create or replace function public.tmr_announce_request()
returns trigger language plpgsql security definer set search_path=public as $$
declare v_name text;
begin
 select full_name into v_name from public.tmr_guard_profiles where id=new.guard_id;
 insert into public.tmr_announcements(title,body,category,created_by)
 values('Pengajuan baru: '||new.type,
        coalesce(v_name,'Petugas')||' mengajukan '||new.type||' tanggal '||new.start_date||' sampai '||new.end_date||'.',
        'Pengajuan',new.guard_id);
 return new;
end $$;
drop trigger if exists tmr_request_announcement on public.tmr_guard_requests;
create trigger tmr_request_announcement after insert on public.tmr_guard_requests
for each row execute procedure public.tmr_announce_request();

create or replace function public.tmr_announce_request_decision()
returns trigger language plpgsql security definer set search_path=public as $$
declare v_name text;
begin
 if old.status is distinct from new.status then
  select full_name into v_name from public.tmr_guard_profiles where id=new.guard_id;
  insert into public.tmr_announcements(title,body,category,created_by)
  values('Status pengajuan diperbarui',
         'Pengajuan '||new.type||' milik '||coalesce(v_name,'Petugas')||' telah '||lower(new.status)||'.',
         'Keputusan Pengurus',new.reviewed_by);
 end if;
 return new;
end $$;
drop trigger if exists tmr_request_decision_announcement on public.tmr_guard_requests;
create trigger tmr_request_decision_announcement after update of status on public.tmr_guard_requests
for each row execute procedure public.tmr_announce_request_decision();

-- Check point hanya boleh dicatat pukul 00.00 sampai sebelum 01.00 WIB.
-- Geofence database-side: titik pusat yang diberikan pengguna, radius awal 250 meter.
create or replace function public.tmr_distance_m(lat1 double precision, lon1 double precision,
                                                  lat2 double precision, lon2 double precision)
returns double precision language sql immutable as $$
 select 2*6371000*asin(sqrt(
   power(sin(radians(lat2-lat1)/2),2) +
   cos(radians(lat1))*cos(radians(lat2))*power(sin(radians(lon2-lon1)/2),2)
 ));
$$;


create or replace function public.tmr_validate_checkpoint_time()
returns trigger language plpgsql as $$
declare v_time time; v_shift_date date;
begin
 v_time := (new.checked_at at time zone 'Asia/Jakarta')::time;
 v_shift_date := (new.checked_at at time zone 'Asia/Jakarta')::date;
 if v_time < time '08:00' then v_shift_date := v_shift_date - 1; end if;
 if new.shift_date <> v_shift_date then raise exception 'Tanggal shift check point tidak sesuai waktu server.'; end if;
 if v_time < time '00:00' or v_time >= time '01:00' then
   raise exception 'Check point hanya diizinkan pukul 00.00-01.00 WIB.';
 end if;
 if public.tmr_distance_m(new.latitude,new.longitude,-7.3889959,109.2711206) > 250 then
   raise exception 'Lokasi check point berada di luar radius perumahan (250 meter).';
 end if;
 return new;
end $$;
drop trigger if exists tmr_checkpoint_time_guard on public.tmr_checkpoints;
create trigger tmr_checkpoint_time_guard before insert on public.tmr_checkpoints
for each row execute procedure public.tmr_validate_checkpoint_time();



-- Waktu absensi ditentukan server database, bukan jam perangkat petugas.
create or replace function public.tmr_set_attendance_server_time()
returns trigger language plpgsql as $$
declare v_time time; v_shift_date date;
begin
 v_time := (now() at time zone 'Asia/Jakarta')::time;
 v_shift_date := (now() at time zone 'Asia/Jakarta')::date;
 if v_time < time '08:00' then v_shift_date := v_shift_date - 1; end if;
 if tg_op='INSERT' then
   if new.shift_date <> v_shift_date then raise exception 'Tanggal shift tidak sesuai waktu server.'; end if;
   new.check_in_at := now();
   new.check_out_at := null;
   new.check_out_photo := null;
   if public.tmr_distance_m(new.check_in_lat,new.check_in_lng,-7.3889959,109.2711206) > 250 then
     raise exception 'Lokasi berada di luar radius area perumahan (250 meter).';
   end if;
   v_time := (new.check_in_at at time zone 'Asia/Jakarta')::time;
   if v_time < time '19:00' then
     raise exception 'Absen masuk hanya dapat dilakukan mulai pukul 19.00 WIB.';
   end if;
 elsif tg_op='UPDATE' and old.check_out_at is null and new.check_out_photo is not null then
   new.check_in_at := old.check_in_at;
   if new.check_out_lat is null or new.check_out_lng is null then
     raise exception 'Koordinat GPS pulang wajib tersedia.';
   end if;
   if public.tmr_distance_m(new.check_out_lat,new.check_out_lng,-7.3889959,109.2711206) > 250 then
     raise exception 'Lokasi pulang berada di luar radius area perumahan (250 meter).';
   end if;
   new.check_out_at := now();
   v_time := (new.check_out_at at time zone 'Asia/Jakarta')::time;
   if v_time > time '07:59:59' then
     raise exception 'Absen pulang hanya dapat dilakukan sampai pukul 07.59 WIB.';
   end if;
 end if;
 return new;
end $$;
drop trigger if exists tmr_attendance_server_clock on public.tmr_attendance;
create trigger tmr_attendance_server_clock before insert or update on public.tmr_attendance
for each row execute procedure public.tmr_set_attendance_server_time();


create or replace function public.tmr_announce_attendance()
returns trigger language plpgsql security definer set search_path=public as $$
declare v_name text;
begin
 select full_name into v_name from public.tmr_guard_profiles where id=new.guard_id;
 if tg_op='INSERT' then
  insert into public.tmr_announcements(title,body,category,created_by)
  values('Satpam mulai bertugas',coalesce(v_name,'Petugas')||' melakukan absen masuk untuk shift malam '||new.shift_date||'.','Kehadiran',new.guard_id);
 elsif old.check_out_at is null and new.check_out_at is not null then
  insert into public.tmr_announcements(title,body,category,created_by)
  values('Satpam menyelesaikan tugas',coalesce(v_name,'Petugas')||' telah absen pulang untuk shift malam '||new.shift_date||'.','Kehadiran',new.guard_id);
 end if;
 return new;
end $$;
drop trigger if exists tmr_attendance_announcement on public.tmr_attendance;
create trigger tmr_attendance_announcement after insert or update on public.tmr_attendance
for each row execute procedure public.tmr_announce_attendance();

create or replace function public.tmr_announce_checkpoint()
returns trigger language plpgsql security definer set search_path=public as $$
declare v_name text;
begin
 select full_name into v_name from public.tmr_guard_profiles where id=new.guard_id;
 insert into public.tmr_announcements(title,body,category,created_by)
 values('Check point patroli tercatat',coalesce(v_name,'Petugas')||' mengirim bukti patroli pada '||to_char(new.checked_at at time zone 'Asia/Jakarta','DD Mon YYYY HH24:MI')||' WIB.','Patroli',new.guard_id);
 return new;
end $$;
drop trigger if exists tmr_checkpoint_announcement on public.tmr_checkpoints;
create trigger tmr_checkpoint_announcement after insert on public.tmr_checkpoints
for each row execute procedure public.tmr_announce_checkpoint();

-- RLS
alter table public.tmr_guard_profiles enable row level security;
alter table public.tmr_attendance enable row level security;
alter table public.tmr_checkpoints enable row level security;
alter table public.tmr_guard_requests enable row level security;
alter table public.tmr_incident_reports enable row level security;
alter table public.tmr_announcements enable row level security;

DROP POLICY IF EXISTS "TMR profile read self or admin" ON public.tmr_guard_profiles;
create policy "TMR profile read self or admin" on public.tmr_guard_profiles
for select to authenticated using(id=auth.uid() or public.tmr_is_admin());
DROP POLICY IF EXISTS "TMR profile update self limited" ON public.tmr_guard_profiles;
create policy "TMR profile update self limited" on public.tmr_guard_profiles
for update to authenticated using(id=auth.uid() or public.tmr_is_admin())
with check(id=auth.uid() or public.tmr_is_admin());

DROP POLICY IF EXISTS "TMR attendance read own or admin" ON public.tmr_attendance;
create policy "TMR attendance read own or admin" on public.tmr_attendance
for select to authenticated using(guard_id=auth.uid() or public.tmr_is_admin());
DROP POLICY IF EXISTS "TMR attendance insert own" ON public.tmr_attendance;
create policy "TMR attendance insert own" on public.tmr_attendance
for insert to authenticated with check(guard_id=auth.uid());
DROP POLICY IF EXISTS "TMR attendance update own or admin" ON public.tmr_attendance;
create policy "TMR attendance update own or admin" on public.tmr_attendance
for update to authenticated using(guard_id=auth.uid() or public.tmr_is_admin())
with check(guard_id=auth.uid() or public.tmr_is_admin());

DROP POLICY IF EXISTS "TMR checkpoint read own or admin" ON public.tmr_checkpoints;
create policy "TMR checkpoint read own or admin" on public.tmr_checkpoints
for select to authenticated using(guard_id=auth.uid() or public.tmr_is_admin());
DROP POLICY IF EXISTS "TMR checkpoint insert own" ON public.tmr_checkpoints;
create policy "TMR checkpoint insert own" on public.tmr_checkpoints
for insert to authenticated with check(guard_id=auth.uid());

DROP POLICY IF EXISTS "TMR requests read own or admin" ON public.tmr_guard_requests;
create policy "TMR requests read own or admin" on public.tmr_guard_requests
for select to authenticated using(guard_id=auth.uid() or public.tmr_is_admin());
DROP POLICY IF EXISTS "TMR requests insert own" ON public.tmr_guard_requests;
create policy "TMR requests insert own" on public.tmr_guard_requests
for insert to authenticated with check(guard_id=auth.uid());
DROP POLICY IF EXISTS "TMR requests update admin only" ON public.tmr_guard_requests;
create policy "TMR requests update admin only" on public.tmr_guard_requests
for update to authenticated using(public.tmr_is_admin()) with check(public.tmr_is_admin());

DROP POLICY IF EXISTS "TMR reports read own or admin" ON public.tmr_incident_reports;
create policy "TMR reports read own or admin" on public.tmr_incident_reports
for select to authenticated using(guard_id=auth.uid() or public.tmr_is_admin());
DROP POLICY IF EXISTS "TMR reports insert own" ON public.tmr_incident_reports;
create policy "TMR reports insert own" on public.tmr_incident_reports
for insert to authenticated with check(guard_id=auth.uid());
DROP POLICY IF EXISTS "TMR reports update admin" ON public.tmr_incident_reports;
create policy "TMR reports update admin" on public.tmr_incident_reports
for update to authenticated using(public.tmr_is_admin()) with check(public.tmr_is_admin());

DROP POLICY IF EXISTS "TMR announcements read authenticated" ON public.tmr_announcements;
create policy "TMR announcements read authenticated" on public.tmr_announcements
for select to authenticated using(true);
DROP POLICY IF EXISTS "TMR announcements insert admin" ON public.tmr_announcements;
create policy "TMR announcements insert admin" on public.tmr_announcements
for insert to authenticated with check(public.tmr_is_admin());

-- Private storage bucket for attendance, patrol and incident evidence.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('tmr-private','tmr-private',false,8388608,array['image/jpeg','image/png','image/webp','application/pdf'])
on conflict(id) do update set public=false,file_size_limit=8388608;

DROP POLICY IF EXISTS "TMR users upload own evidence" ON storage.objects;
create policy "TMR users upload own evidence" on storage.objects
for insert to authenticated with check(bucket_id='tmr-private' and (storage.foldername(name))[1]=auth.uid()::text);
DROP POLICY IF EXISTS "TMR users read own evidence or admin" ON storage.objects;
create policy "TMR users read own evidence or admin" on storage.objects
for select to authenticated using(bucket_id='tmr-private' and ((storage.foldername(name))[1]=auth.uid()::text or public.tmr_is_admin()));
DROP POLICY IF EXISTS "TMR users update own evidence" ON storage.objects;
create policy "TMR users update own evidence" on storage.objects
for update to authenticated using(bucket_id='tmr-private' and (storage.foldername(name))[1]=auth.uid()::text)
with check(bucket_id='tmr-private' and (storage.foldername(name))[1]=auth.uid()::text);

-- Setelah akun pengurus mendaftar, jalankan perintah berikut dengan email pengurus:
-- update public.tmr_guard_profiles p set role='admin'
-- from auth.users u where p.id=u.id and u.email='EMAIL_PENGURUS';
-- Radius validasi GPS awal disetel di frontend menjadi 250 meter; ubah di index.html bila perlu.

-- Hak kolom profil dibatasi agar satpam tidak dapat menaikkan role sendiri.
revoke update on public.tmr_guard_profiles from authenticated;
grant update(full_name, phone) on public.tmr_guard_profiles to authenticated;
grant select on public.tmr_guard_profiles, public.tmr_attendance, public.tmr_checkpoints,
  public.tmr_guard_requests, public.tmr_incident_reports, public.tmr_announcements to authenticated;
grant insert on public.tmr_attendance, public.tmr_checkpoints, public.tmr_guard_requests,
  public.tmr_incident_reports to authenticated;
revoke update on public.tmr_attendance from authenticated;
grant update(check_out_photo, check_out_lat, check_out_lng, check_out_accuracy, checkout_notes)
  on public.tmr_attendance to authenticated;
grant update on public.tmr_guard_requests, public.tmr_incident_reports to authenticated;
