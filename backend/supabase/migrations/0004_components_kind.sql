-- Assemblies: a library entry that wraps several components in one container
-- .skp (kind = 'assembly'). Plain components stay the default.
alter table public.components
  add column if not exists kind text not null default 'component'
  check (kind in ('component', 'assembly'));
