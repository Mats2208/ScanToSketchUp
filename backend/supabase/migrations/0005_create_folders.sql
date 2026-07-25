-- 0005 — tabla folders (agrupación opcional de escaneos) + RLS por dueño +
-- scans.folder_id nullable. Opcional siempre: un escaneo sin carpeta es el
-- estado válido por defecto, el flujo de upload/listado existente no cambia.

create table if not exists public.folders (
  id         uuid primary key default gen_random_uuid(),
  owner_id   uuid not null references auth.users (id) on delete cascade,
  name       text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists folders_owner_id_idx on public.folders (owner_id, created_at desc);

alter table public.folders enable row level security;

create policy folders_select_own on public.folders
  for select using (owner_id = auth.uid());
create policy folders_insert_own on public.folders
  for insert with check (owner_id = auth.uid());
create policy folders_update_own on public.folders
  for update using (owner_id = auth.uid()) with check (owner_id = auth.uid());
create policy folders_delete_own on public.folders
  for delete using (owner_id = auth.uid());

-- Reusa el trigger de updated_at ya creado en 0001.
create trigger folders_set_updated_at
  before update on public.folders
  for each row execute function public.set_updated_at();

-- Un escaneo puede pertenecer a una carpeta. Borrar la carpeta NUNCA borra
-- escaneos — solo los deja sin carpeta.
alter table public.scans add column if not exists folder_id uuid references public.folders (id) on delete set null;
create index if not exists scans_folder_id_idx on public.scans (folder_id);
