-- الزوار (anon) لا ينفّذون إلا list_teachers
revoke execute on function public.handle_new_user() from public, anon, authenticated;
revoke execute on function public.protect_profile_columns() from public, anon, authenticated;
revoke execute on function public.admin_add_credit(uuid,int) from public, anon;
revoke execute on function public.admin_set_stage(uuid,public.crm_stage) from public, anon;
revoke execute on function public.available_slots(uuid,int) from public, anon;
revoke execute on function public.book_lesson(uuid,timestamptz) from public, anon;
revoke execute on function public.cancel_lesson(uuid) from public, anon;
revoke execute on function public.demo_purchase(text) from public, anon;
revoke execute on function public.join_lesson(uuid) from public, anon;
revoke execute on function public.mark_notifications_read() from public, anon;
revoke execute on function public.start_trial() from public, anon;
revoke execute on function public.toggle_availability(int,int) from public, anon;
revoke execute on function public.is_admin() from public, anon;
revoke execute on function public.my_role() from public, anon;
alter default privileges in schema public revoke execute on functions from anon;
