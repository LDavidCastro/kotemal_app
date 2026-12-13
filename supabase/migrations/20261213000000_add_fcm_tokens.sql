-- Tokens de Firebase Cloud Messaging usados por
-- supabase/functions/send-push-notification.
--
-- profiles.fcm_token: token del usuario autenticado (staff o cliente), se
-- sincroniza desde PushNotificationService.syncTokenWithSupabase().
-- orders.customer_fcm_token: token del dispositivo que creó el pedido, para
-- avisar a clientes invitados sin cuenta.

alter table public.profiles
  add column if not exists fcm_token text;

alter table public.orders
  add column if not exists customer_fcm_token text;

create index if not exists profiles_fcm_token_idx
  on public.profiles (fcm_token);
