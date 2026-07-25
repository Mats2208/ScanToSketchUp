-- 0001 — tabla scans + RLS por dueño + bucket privado 'scans' + políticas de Storage.
-- Aplicada al proyecto Supabase con el MCP (apply_migration). Realiza la capa de
-- datos del contrato /v1 (shared/docs/CLOUD_API.md §4-6).

-- Metadata de escaneos. id = scanId del manifest.
create table if not exists public.scans (
  id            uuid primary key,
  owner_id      uuid not null references auth.users (id) on delete cascade,
  project_name  text not null,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  size_bytes    bigint not null default 0,
  sha256        text,
  status        text not null default 'complete' check (status in ('draft', 'complete')),
  storage_path  text not null,
  format_version text not null default '0.1.0'
);

create index if not exists scans_owner_id_idx on public.scans (owner_id, created_at desc);

alter table public.scans enable row level security;

-- Cada usuario ve/gestiona SOLO sus escaneos.
create policy scans_select_own on public.scans
  for select using (owner_id = auth.uid());
create policy scans_insert_own on public.scans
  for insert with check (owner_id = auth.uid());
create policy scans_update_own on public.scans
  for update using (owner_id = auth.uid()) with check (owner_id = auth.uid());
create policy scans_delete_own on public.scans
  for delete using (owner_id = auth.uid());

-- updated_at automático.
create or replace function public.set_updated_at()
returns trigger language plpgsql as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

create trigger scans_set_updated_at
  before update on public.scans
  for each row execute function public.set_updated_at();

-- Bucket privado de paquetes .scanpkg.
insert into storage.buckets (id, name, public)
values ('scans', 'scans', false)
on conflict (id) do nothing;

-- Storage RLS: el nombre del objeto es "<userId>/<scanId>.scanpkg", así que el
-- primer segmento del path debe ser el uid del usuario autenticado.
create policy scans_objects_select_own on storage.objects
  for select using (bucket_id = 'scans' and (storage.foldername(name))[1] = auth.uid()::text);
create policy scans_objects_insert_own on storage.objects
  for insert with check (bucket_id = 'scans' and (storage.foldername(name))[1] = auth.uid()::text);
create policy scans_objects_update_own on storage.objects
  for update using (bucket_id = 'scans' and (storage.foldername(name))[1] = auth.uid()::text);
create policy scans_objects_delete_own on storage.objects
  for delete using (bucket_id = 'scans' and (storage.foldername(name))[1] = auth.uid()::text);
