-- 0002 — fija search_path de la función (advisor de seguridad
-- function_search_path_mutable). Sin esto la función es sensible a un search_path
-- manipulado por el llamador.
alter function public.set_updated_at() set search_path = '';
