-- Group chat: indexes for loading a group's latest messages and their read ticks.
-- Harmless while chats are small; keeps them quick as they grow. No new tables or columns.
-- NOT APPLIED: waiting on Matt's yes.
create index if not exists group_messages_group_created_idx on public.group_messages (group_id, created_at);
create index if not exists message_reads_message_id_idx on public.message_reads (message_id);
