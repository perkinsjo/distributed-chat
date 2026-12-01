CREATE TABLE rooms (
    id          uuid        PRIMARY KEY,
    name        text        NOT NULL,
    created_by  text        NOT NULL,
    created_at  timestamptz NOT NULL,
    origin_node smallint    NOT NULL,
    changed_seq bigint      NOT NULL
);

CREATE TABLE messages (
    id          uuid        PRIMARY KEY,
    room_id     uuid        NOT NULL,
    sender      text        NOT NULL,
    body        text        NOT NULL,
    created_at  timestamptz NOT NULL,
    origin_node smallint    NOT NULL,
    changed_seq bigint      NOT NULL
);

CREATE TABLE subscriptions (
    room_id     uuid     NOT NULL,
    user_id     text     NOT NULL,
    subscribed  boolean  NOT NULL,
    version     bigint   NOT NULL,
    origin_node smallint NOT NULL,
    changed_seq bigint   NOT NULL,
    PRIMARY KEY (room_id, user_id)
);

-- Sync bookkeeping: changed_seq and version are set by triggers. Don't write them.

-- One change log per node, shared by all tables.
CREATE SEQUENCE change_seq AS bigint;

CREATE FUNCTION stamp_changed_seq() RETURNS trigger AS $$
BEGIN
    PERFORM pg_advisory_xact_lock(1);  -- held until commit so numbers commit in order
    NEW.changed_seq := nextval('change_seq');
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Updates are stamped only if something actually changed.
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

CREATE FUNCTION set_subscription_version() RETURNS trigger AS $$
DECLARE
    now_version bigint := (extract(epoch FROM clock_timestamp()) * 1000)::bigint << 16;
BEGIN
    IF current_setting('app.syncing', true) = 'on' THEN
        RETURN NEW;  -- sync worker writes keep their replicated version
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

-- Must sort before subscriptions_stamp_* so it fires first. Don't rename.
CREATE TRIGGER subscriptions_set_version BEFORE INSERT OR UPDATE ON subscriptions
    FOR EACH ROW EXECUTE FUNCTION set_subscription_version();
