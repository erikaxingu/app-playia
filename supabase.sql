-- PlayIA · AppIA - 2026
-- Ejecutar en Supabase Xingu IAs antes de publicar.
-- Respaldo por cuenta: jugadores, historial y tema.
create table if not exists playia_backups(user_id uuid primary key references auth.users on delete cascade, payload jsonb not null, updated_at timestamptz not null);
alter table playia_backups enable row level security;
drop policy if exists propio on playia_backups;
create policy propio on playia_backups for all using (auth.uid()=user_id) with check (auth.uid()=user_id);

-- Reseñas reales: una por cuenta, alias público, solo se publican con autorización.
create table if not exists playia_resenas(user_id uuid primary key references auth.users on delete cascade, estrellas int check (estrellas between 1 and 5), texto text, alias_publico text, autoriza_publicar boolean default false, creada_en timestamptz default now(), actualizada_en timestamptz default now());
alter table playia_resenas enable row level security;
drop policy if exists propia on playia_resenas;
create policy propia on playia_resenas for all using (auth.uid()=user_id) with check (auth.uid()=user_id);
drop policy if exists publicas on playia_resenas;
create policy publicas on playia_resenas for select using (autoriza_publicar);

grant select,insert,update,delete on playia_backups to authenticated;
grant select on playia_resenas to anon,authenticated;
grant insert,update,delete on playia_resenas to authenticated;
notify pgrst,'reload schema';
