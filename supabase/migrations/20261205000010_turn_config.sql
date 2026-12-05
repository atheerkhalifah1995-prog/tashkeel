-- إعداد خادم TURN (Metered / Open Relay): يُحفظ في Vault
--   select vault.create_secret('<METERED_API_KEY>', 'turn_api_key');
--   select vault.create_secret('https://<app>.metered.live/api/v1/turn/credentials', 'turn_api_url');
create or replace function public.get_turn_config()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'key', (select decrypted_secret from vault.decrypted_secrets where name = 'turn_api_key'),
    'url', (select decrypted_secret from vault.decrypted_secrets where name = 'turn_api_url'),
    'static', (select decrypted_secret from vault.decrypted_secrets where name = 'turn_static_json'))
$$;
revoke execute on function public.get_turn_config() from public, anon, authenticated;
grant execute on function public.get_turn_config() to service_role;
