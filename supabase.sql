-- Tazos · modo en liña (proxecto Supabase "xogos"; todo leva o prefixo taz_)
-- Seguridade: cada navegador ten unha chave secreta (só se garda o seu hash) e mándaa
-- en cada petición nas cabeceiras x-taz-uid e x-taz-key. As políticas só deixan
-- cambiar o que é teu, ou os tazos e a partida dunha partida na que xogas.

-- 1. Chaves dos xogadores (ninguén as pode ler; só se poden crear)
create table if not exists public.taz_keys (
  uid text primary key check (char_length(uid) between 8 and 64),
  chave text not null,
  created_at timestamptz not null default now()
);
alter table public.taz_keys enable row level security;
create or replace function public.taz_keys_hash() returns trigger language plpgsql set search_path = public as $$
begin
  if char_length(new.chave) < 20 then raise exception 'chave curta'; end if;
  new.chave := encode(sha256(convert_to(new.chave, 'UTF8')), 'hex');
  return new;
end $$;
drop trigger if exists taz_keys_hash on public.taz_keys;
create trigger taz_keys_hash before insert on public.taz_keys for each row execute function public.taz_keys_hash();
create policy "taz rexistrar chave" on public.taz_keys for insert to anon, authenticated with check (true);

-- 2. Quen fai a petición (null se a chave non casa)
create or replace function public.taz_uid() returns text
language sql stable security definer set search_path = public as $$
  select k.uid from public.taz_keys k
  where k.uid = nullif(current_setting('request.headers', true), '')::json->>'x-taz-uid'
    and k.chave = encode(sha256(convert_to(coalesce(nullif(current_setting('request.headers', true), '')::json->>'x-taz-key', ''), 'UTF8')), 'hex')
$$;

-- 3. Documentos do xogo
create table if not exists public.taz_docs (
  col text not null check (col in ('xogadores','tazos','desenos','partidas')),
  id text not null check (char_length(id) between 1 and 64),
  data jsonb not null default '{}'::jsonb check (pg_column_size(data) < 200000),
  updated_at timestamptz not null default now(),
  primary key (col, id)
);
create index if not exists taz_docs_col_upd on public.taz_docs (col, updated_at desc);
create index if not exists taz_docs_tazos_owner on public.taz_docs ((data->>'o')) where col = 'tazos';
alter table public.taz_docs enable row level security;

-- ¿xoga quen pregunta na partida mid?
create or replace function public.taz_participa(mid text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.taz_docs p where p.col = 'partidas' and p.id = mid
    and public.taz_uid() is not null and public.taz_uid() in (p.data->>'a', p.data->>'b'))
$$;

create policy "taz ler" on public.taz_docs for select to anon, authenticated using (true);

create policy "taz crear" on public.taz_docs for insert to anon, authenticated with check (
  public.taz_uid() is not null and (
       (col = 'xogadores' and id = public.taz_uid())
    or (col = 'tazos'     and data->>'o' = public.taz_uid())
    or (col = 'desenos'   and data->>'a' = public.taz_uid())
    or (col = 'partidas'  and data->>'a' = public.taz_uid())
  ));

create policy "taz cambiar" on public.taz_docs for update to anon, authenticated
using (
  public.taz_uid() is not null and (
       (col = 'xogadores' and id = public.taz_uid())
    or (col = 'desenos'   and data->>'a' = public.taz_uid())
    or (col = 'tazos'     and (data->>'o' = public.taz_uid() or public.taz_participa(data->>'x')))
    or (col = 'partidas'  and (public.taz_uid() in (data->>'a', data->>'b')
                               or (data->>'b' is null and data->>'st' = 'aberta')))
  ))
with check (
  public.taz_uid() is not null and (
       (col = 'xogadores' and id = public.taz_uid())
    or (col = 'desenos'   and data->>'a' = public.taz_uid())
    or (col = 'tazos')
    or (col = 'partidas'  and public.taz_uid() in (data->>'a', data->>'b'))
  ));

-- 4. Tempo real (só engade esta táboa á publicación)
alter publication supabase_realtime add table public.taz_docs;

-- 5. Escrituras dende o navegador: a identidade vai no corpo da petición (as cabeceiras propias
--    non chegan sempre á base de datos). As mesmas políticas de arriba deciden se se pode.
create or replace function public.taz_gardar(p_uid text, p_chave text, p_col text, p_id text, p_data jsonb, p_modo text)
returns boolean language plpgsql security invoker set search_path = public as $$
declare n int;
begin
  perform set_config('request.headers', json_build_object('x-taz-uid', p_uid, 'x-taz-key', p_chave)::text, true);
  if p_modo = 'crear' then
    insert into public.taz_docs(col, id, data, updated_at) values (p_col, p_id, p_data, now())
    on conflict (col, id) do update set data = excluded.data, updated_at = now();
    return true;
  elsif p_modo = 'cambiar' then
    update public.taz_docs set data = p_data, updated_at = now() where col = p_col and id = p_id;
    get diagnostics n = row_count;
    return n > 0;
  end if;
  return false;
end $$;
grant execute on function public.taz_gardar(text, text, text, text, jsonb, text) to anon, authenticated;
