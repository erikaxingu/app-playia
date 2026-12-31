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

-- ===== Salas multijugador: cada quien en su dispositivo =====
-- Anfitriona con cuenta crea la sala; invitadas entran solo con nombre.
-- Sin acceso directo a tablas: todo pasa por RPC con código + secreto de jugadora.
create table if not exists playia_salas(
  codigo text primary key check (codigo ~ '^[A-Z2-9]{6}$'),
  anfitriona_id uuid not null references auth.users on delete cascade,
  estado jsonb not null default '{"fase":"espera","juego":null,"jugadores":[],"puntos":{},"datos":{},"mensaje":""}'::jsonb,
  version bigint not null default 1,
  creada_en timestamptz not null default now(),
  actualizada_en timestamptz not null default now(),
  expira_en timestamptz not null default now()+interval '12 hours');
create table if not exists playia_sala_jugadores(
  codigo text not null references playia_salas(codigo) on delete cascade,
  jugador_id text not null,
  nombre text not null check (char_length(nombre) between 1 and 40),
  es_anfitriona boolean not null default false,
  secreto_hash text not null,
  ultimo_latido timestamptz not null default now(),
  creado_en timestamptz not null default now(),
  primary key (codigo,jugador_id));
alter table playia_salas enable row level security;
alter table playia_sala_jugadores enable row level security;
revoke all on playia_salas,playia_sala_jugadores from anon,authenticated;

create or replace function public.playia_sala_json(p_codigo text)
returns jsonb language sql stable security definer set search_path=public as $$
  select jsonb_build_object('codigo',s.codigo,'estado',s.estado,'version',s.version,
    'jugadores',coalesce((select jsonb_agg(jsonb_build_object(
      'id',j.jugador_id,'nombre',j.nombre,'es_anfitriona',j.es_anfitriona,
      'ultimo_latido',j.ultimo_latido) order by j.creado_en)
      from public.playia_sala_jugadores j where j.codigo=s.codigo),'[]'::jsonb))
  from public.playia_salas s where s.codigo=p_codigo and s.expira_en>now()
$$;

create or replace function public.playia_crear_sala(p_nombre text,p_jugador_id text,p_secreto text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_codigo text; v_letras text:='ABCDEFGHJKMNPQRSTUVWXYZ23456789'; i int;
begin
  if auth.uid() is null then raise exception 'Necesitas cuenta para crear una sala'; end if;
  delete from public.playia_salas where expira_en<=now();
  loop
    v_codigo:='';
    for i in 1..6 loop v_codigo:=v_codigo||substr(v_letras,1+floor(random()*length(v_letras))::int,1); end loop;
    exit when not exists(select 1 from public.playia_salas where codigo=v_codigo);
  end loop;
  insert into public.playia_salas(codigo,anfitriona_id) values(v_codigo,auth.uid());
  insert into public.playia_sala_jugadores(codigo,jugador_id,nombre,es_anfitriona,secreto_hash)
    values(v_codigo,p_jugador_id,left(trim(p_nombre),40),true,
      encode(sha256(convert_to(p_secreto,'utf8')),'hex'));
  return public.playia_sala_json(v_codigo);
end $$;

create or replace function public.playia_unirse_sala(p_codigo text,p_nombre text,p_jugador_id text,p_secreto text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_codigo text:=upper(trim(p_codigo)); v_existe boolean; v_total int; v_anfitriona boolean;
begin
  delete from public.playia_salas where expira_en<=now();
  if not exists(select 1 from public.playia_salas where codigo=v_codigo) then
    raise exception 'La sala no existe o ya expiro'; end if;
  select exists(select 1 from public.playia_sala_jugadores
    where codigo=v_codigo and jugador_id=p_jugador_id) into v_existe;
  select count(*) into v_total from public.playia_sala_jugadores where codigo=v_codigo;
  if not v_existe and v_total>=10 then raise exception 'La sala esta llena'; end if;
  insert into public.playia_sala_jugadores(codigo,jugador_id,nombre,secreto_hash)
    values(v_codigo,p_jugador_id,left(trim(p_nombre),40),
      encode(sha256(convert_to(p_secreto,'utf8')),'hex'))
  on conflict (codigo,jugador_id) do update
    set nombre=excluded.nombre,ultimo_latido=now()
    where public.playia_sala_jugadores.secreto_hash=excluded.secreto_hash;
  if not found then raise exception 'Identidad de jugadora no valida'; end if;
  select es_anfitriona into v_anfitriona from public.playia_sala_jugadores
    where codigo=v_codigo and jugador_id=p_jugador_id;
  return public.playia_sala_json(v_codigo)||jsonb_build_object('es_anfitriona',coalesce(v_anfitriona,false));
end $$;

create or replace function public.playia_obtener_sala(p_codigo text)
returns jsonb language plpgsql stable security definer set search_path=public as $$
declare v jsonb;
begin
  v:=public.playia_sala_json(upper(trim(p_codigo)));
  if v is null then raise exception 'La sala no existe o ya expiro'; end if;
  return v;
end $$;

create or replace function public.playia_actualizar_sala(p_codigo text,p_jugador_id text,p_secreto text,p_estado jsonb,p_version bigint)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_version bigint;
begin
  if not exists(select 1 from public.playia_sala_jugadores where codigo=upper(trim(p_codigo))
      and jugador_id=p_jugador_id
      and secreto_hash=encode(sha256(convert_to(p_secreto,'utf8')),'hex')) then
    raise exception 'No eres parte de esta sala'; end if;
  update public.playia_salas set estado=p_estado,version=version+1,actualizada_en=now()
    where codigo=upper(trim(p_codigo)) and version=p_version and expira_en>now()
    returning version into v_version;
  if v_version is null then raise exception 'Conflicto de version, recarga la sala'; end if;
  update public.playia_sala_jugadores set ultimo_latido=now()
    where codigo=upper(trim(p_codigo)) and jugador_id=p_jugador_id;
  return jsonb_build_object('version',v_version);
end $$;

create or replace function public.playia_controlar_sala(p_codigo text,p_jugador_id text,p_secreto text,p_estado jsonb,p_version bigint)
returns jsonb language plpgsql security definer set search_path=public as $$
begin
  if not exists(select 1 from public.playia_sala_jugadores where codigo=upper(trim(p_codigo))
      and jugador_id=p_jugador_id and es_anfitriona
      and secreto_hash=encode(sha256(convert_to(p_secreto,'utf8')),'hex')) then
    raise exception 'Solo la anfitriona controla la sala'; end if;
  return public.playia_actualizar_sala(p_codigo,p_jugador_id,p_secreto,p_estado,p_version);
end $$;

create or replace function public.playia_latido(p_codigo text,p_jugador_id text,p_secreto text)
returns void language sql security definer set search_path=public as $$
  update public.playia_sala_jugadores set ultimo_latido=now()
  where codigo=upper(trim(p_codigo)) and jugador_id=p_jugador_id
    and secreto_hash=encode(sha256(convert_to(p_secreto,'utf8')),'hex')
$$;

create or replace function public.playia_salir_sala(p_codigo text,p_jugador_id text,p_secreto text)
returns void language sql security definer set search_path=public as $$
  delete from public.playia_sala_jugadores
  where codigo=upper(trim(p_codigo)) and jugador_id=p_jugador_id and not es_anfitriona
    and secreto_hash=encode(sha256(convert_to(p_secreto,'utf8')),'hex')
$$;

create or replace function public.playia_cerrar_sala(p_codigo text,p_jugador_id text,p_secreto text)
returns void language plpgsql security definer set search_path=public as $$
begin
  if not exists(select 1 from public.playia_sala_jugadores where codigo=upper(trim(p_codigo))
      and jugador_id=p_jugador_id and es_anfitriona
      and secreto_hash=encode(sha256(convert_to(p_secreto,'utf8')),'hex')) then
    raise exception 'Solo la anfitriona cierra la sala'; end if;
  delete from public.playia_salas where codigo=upper(trim(p_codigo));
end $$;

revoke all on function public.playia_sala_json(text) from public,anon,authenticated;
grant execute on function public.playia_crear_sala(text,text,text) to authenticated;
grant execute on function public.playia_unirse_sala(text,text,text,text) to anon,authenticated;
grant execute on function public.playia_obtener_sala(text) to anon,authenticated;
grant execute on function public.playia_actualizar_sala(text,text,text,jsonb,bigint) to anon,authenticated;
grant execute on function public.playia_controlar_sala(text,text,text,jsonb,bigint) to anon,authenticated;
grant execute on function public.playia_latido(text,text,text) to anon,authenticated;
grant execute on function public.playia_salir_sala(text,text,text) to anon,authenticated;
grant execute on function public.playia_cerrar_sala(text,text,text) to anon,authenticated;
notify pgrst,'reload schema';
