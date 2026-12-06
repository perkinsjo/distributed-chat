-- Distributed Live Chat: Postgres schema (one copy per database node)
-- Requires PostgreSQL 13 or later.
--
-- Columns the API writes:
--   rooms(id, name, created_by, created_at, origin_node)
--   messages(id, room_id, sender, body, created_at, origin_node)
--   subscriptions(room_id, user_id, subscribed, version, origin_node)
-- changed_seq is set by trigger on every insert and real update; never write it.
-- subscriptions.version is set by trigger on client writes. The API supplies any value
-- (e.g. 0) to satisfy NOT NULL; the trigger replaces it.
-- origin_node and created_at have no defaults: the writer (API or sync worker) must supply them.
--
-- Sync worker: run SET LOCAL app.syncing = 'on' at the start of every sync transaction,
-- so replicated versions are kept exactly as they arrived.

-- ---------------------------------------------------------------------------
-- DEV/TEST ONLY: drops everything so the script can be rerun on a test database.
-- Remove this block before using the file as a real migration.
DROP TABLE IF EXISTS messages, subscriptions, rooms, sync_state, node_info CASCADE;
DROP FUNCTION IF EXISTS stamp_changed_seq() CASCADE;
DROP FUNCTION IF EXISTS set_subscription_version() CASCADE;
DROP SEQUENCE IF EXISTS change_seq;
-- ---------------------------------------------------------------------------

BEGIN;

-- Identity of this database node. Exactly one row.
-- The API reads node_id here and uses it as origin_node for every row it writes.
CREATE TABLE node_info (
    singleton boolean  PRIMARY KEY DEFAULT true CHECK (singleton),
    node_id   smallint NOT NULL
);
-- Change this value on each node (1, 2, 3, ...). Every node must have a unique ID.
INSERT INTO node_info (node_id) VALUES (1);

-- Replicated tables ---------------------------------------------------------

CREATE TABLE rooms (
    id          uuid        PRIMARY KEY,          -- UUIDv7, client-supplied or server-generated
    name        text        NOT NULL,             -- not unique
    created_by  text        NOT NULL,
    created_at  timestamptz NOT NULL,
    origin_node smallint    NOT NULL,             -- node that first accepted the write; sync copies it unchanged
    changed_seq bigint      NOT NULL              -- set by trigger
);

CREATE TABLE messages (
    id          uuid        PRIMARY KEY,          -- UUIDv7; sort order for history
    room_id     uuid        NOT NULL,             -- logical reference to rooms.id; deliberately no FK
    sender      text        NOT NULL,
    body        text        NOT NULL,
    created_at  timestamptz NOT NULL,
    origin_node smallint    NOT NULL,
    changed_seq bigint      NOT NULL
);

CREATE TABLE subscriptions (
    room_id     uuid     NOT NULL,                -- logical reference to rooms.id; deliberately no FK
    user_id     text     NOT NULL,
    subscribed  boolean  NOT NULL,                -- false = unsubscribed (never delete rows)
    version     bigint   NOT NULL,                -- set by trigger; last-writer-wins on (version, origin_node)
    origin_node smallint NOT NULL,                -- tiebreaker
    changed_seq bigint   NOT NULL,
    PRIMARY KEY (room_id, user_id)
);

-- Paginated history: WHERE room_id = $1 AND id < $2 ORDER BY id DESC LIMIT $3
CREATE INDEX messages_room_id_id_idx ON messages (room_id, id);

-- GET /rooms?subscribed=true
CREATE INDEX subscriptions_user_subscribed_idx ON subscriptions (user_id) WHERE subscribed;

-- Sync pulls: WHERE changed_seq > $last_seq ORDER BY changed_seq
-- Unique because each number is used once per node.
CREATE UNIQUE INDEX rooms_changed_seq_idx         ON rooms (changed_seq);
CREATE UNIQUE INDEX messages_changed_seq_idx      ON messages (changed_seq);
CREATE UNIQUE INDEX subscriptions_changed_seq_idx ON subscriptions (changed_seq);

-- Local, not replicated --------------------------------------------------------

-- One row per peer: how far this node has read in that peer's change log.
CREATE TABLE sync_state (
    peer_node               smallint    PRIMARY KEY,
    last_seq_messages        bigint      NOT NULL DEFAULT 0,
    last_seq_rooms           bigint      NOT NULL DEFAULT 0,
    last_seq_subscriptions   bigint      NOT NULL DEFAULT 0,
    updated_at              timestamptz NOT NULL DEFAULT now()
);

-- changed_seq maintenance ------------------------------------------------------

-- One sequence shared by all replicated tables, so each node has a single change log.
CREATE SEQUENCE change_seq AS bigint;

-- Stamps the row with the next number in this node's change log.
-- The advisory lock is held until the transaction commits, so numbers become visible
-- in order and a peer reading the log can never skip a late-committing number.
-- Side effect: write transactions on a node are serialized, so keep them short.
-- Lock key 1 is reserved for this purpose; don't use it elsewhere.
CREATE FUNCTION stamp_changed_seq() RETURNS trigger AS $$
BEGIN
    PERFORM pg_advisory_xact_lock(1);
    NEW.changed_seq := nextval('change_seq');
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Inserts are always stamped. Updates are stamped only if something actually changed,
-- so no-op updates (echoes from sync, idempotent retries) don't consume numbers.

CREATE TRIGGER rooms_stamp_insert BEFORE INSERT ON rooms
    FOR EACH ROW EXECUTE FUNCTION stamp_changed_seq();
CREATE TRIGGER rooms_stamp_update BEFORE UPDATE ON rooms
    FOR EACH ROW WHEN (OLD.* IS DISTINCT FROM NEW.*) EXECUTE FUNCTION stamp_changed_seq();

CREATE TRIGGER messages_stamp_insert BEFORE INSERT ON messages
    FOR EACH ROW EXECUTE FUNCTION stamp_changed_seq();
CREATE TRIGGER messages_stamp_update BEFORE UPDATE ON messages
    FOR EACH ROW WHEN (OLD.* IS DISTINCT FROM NEW.*) EXECUTE FUNCTION stamp_changed_seq();

CREATE TRIGGER subscriptions_stamp_insert BEFORE INSERT ON subscriptions
    FOR EACH ROW EXECUTE FUNCTION stamp_changed_seq();
CREATE TRIGGER subscriptions_stamp_update BEFORE UPDATE ON subscriptions
    FOR EACH ROW WHEN (OLD.* IS DISTINCT FROM NEW.*) EXECUTE FUNCTION stamp_changed_seq();

-- subscriptions.version maintenance ---------------------------------------------

-- Client writes get a version from the database clock: milliseconds since the epoch,
-- shifted left 16 bits to leave room for a logical counter. A change always beats the
-- version it overwrites (OLD.version + 1), even if this node's clock is behind.
-- Updates that don't change `subscribed` keep the old version, whatever value the
-- writer supplied. Sync writes (app.syncing = 'on') are left untouched.
CREATE FUNCTION set_subscription_version() RETURNS trigger AS $$
DECLARE
    now_version bigint := (extract(epoch FROM clock_timestamp()) * 1000)::bigint << 16;
BEGIN
    IF current_setting('app.syncing', true) = 'on' THEN
        RETURN NEW;
    END IF;
    IF TG_OP = 'INSERT' THEN
        NEW.version := now_version;
    ELSIF NEW.subscribed IS DISTINCT FROM OLD.subscribed THEN
        NEW.version := GREATEST(now_version, OLD.version + 1);
    ELSE
        NEW.version := OLD.version;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- BEFORE triggers on a table fire in alphabetical order by name. "set" sorts before
-- "stamp", so the version is final before the changed_seq trigger checks for changes.
CREATE TRIGGER subscriptions_set_version BEFORE INSERT OR UPDATE ON subscriptions
    FOR EACH ROW EXECUTE FUNCTION set_subscription_version();

COMMIT;