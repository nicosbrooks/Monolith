-- The cloud cache: sealed frames a browser left for a phone that was offline. The relay can't open them.
-- One row per record (k is an opaque tag, so a newer edit of the same record replaces the older one).
CREATE TABLE IF NOT EXISTS held (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  room TEXT NOT NULL,
  k TEXT NOT NULL,
  c TEXT NOT NULL,
  size INTEGER NOT NULL,
  at INTEGER NOT NULL
);
CREATE UNIQUE INDEX IF NOT EXISTS held_room_k ON held (room, k);
CREATE INDEX IF NOT EXISTS held_at ON held (at);
