-- Tazos · táboa para o modo en liña (proxecto Supabase "xogos", prefixo taz_)
-- Pégao no SQL Editor de Supabase e preme "Run". Só hai que facelo unha vez.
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
create policy "taz ler" on public.taz_docs for select to anon, authenticated using (true);
create policy "taz crear" on public.taz_docs for insert to anon, authenticated with check (true);
create policy "taz cambiar" on public.taz_docs for update to anon, authenticated using (true) with check (true);
alter publication supabase_realtime add table public.taz_docs;
