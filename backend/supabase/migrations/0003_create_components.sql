-- 0003 — biblioteca de componentes por usuario (espeja 0001 de scans).
-- tabla components + RLS por dueño + bucket privado 'components' + políticas de Storage.
-- Realiza la capa de datos del contrato /v1/components (CLOUD_API.md §7).

-- id = componentId (slug del cliente); PK compuesta con owner_id (el slug puede repetirse entre dueños).
create table if not exists public.components (
  id                text not null,
  owner_id          uuid not null references auth.users (id) on delete cascade,
  name              text not null,
  category          text not null default 'equipos',
  mount_type        text not null default 'free' check (mount_type in ('floor','wall','ceiling','free')),
  width_m           double precision not null,
  depth_m           double precision not null,
  height_m          double precision not null,
  origin_convention text not null default 'center',
  primitive         jsonb,
  clearance         jsonb not null default '{}'::jsonb,
  connections       jsonb not null default '[]'::jsonb,
  thumb             text,                 -- data-uri PNG base64 (chico), inline
  skp_path          text,                 -- <uid>/<id>.skp en el bucket, o null (primitive-only)
  skp_sha256        text,
  size_bytes        bigint not null default 0,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  format_version    text not null default '1.0.0',
  primary key (owner_id, id)
);

create index if not exists components_owner_idx on public.components (owner_id, category, name);

alter table public.components enable row level security;

create policy components_select_own on public.components
  for select using (owner_id = auth.uid());
create policy components_insert_own on public.components
  for insert with check (owner_id = auth.uid());
create policy components_update_own on public.components
  for update using (owner_id = auth.uid()) with check (owner_id = auth.uid());
create policy components_delete_own on public.components
  for delete using (owner_id = auth.uid());

-- reusa public.set_updated_at() de 0001.
create trigger components_set_updated_at
  before update on public.components
  for each row execute function public.set_updated_at();

-- Bucket privado para los .skp de componentes.
insert into storage.buckets (id, name, public)
values ('components', 'components', false)
on conflict (id) do nothing;

create policy components_objects_select_own on storage.objects
  for select using (bucket_id = 'components' and (storage.foldername(name))[1] = auth.uid()::text);
create policy components_objects_insert_own on storage.objects
  for insert with check (bucket_id = 'components' and (storage.foldername(name))[1] = auth.uid()::text);
create policy components_objects_update_own on storage.objects
  for update using (bucket_id = 'components' and (storage.foldername(name))[1] = auth.uid()::text);
create policy components_objects_delete_own on storage.objects
  for delete using (bucket_id = 'components' and (storage.foldername(name))[1] = auth.uid()::text);
