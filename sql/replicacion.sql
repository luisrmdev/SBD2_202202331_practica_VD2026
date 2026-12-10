DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'replicador') THEN
        CREATE ROLE replicador WITH REPLICATION LOGIN PASSWORD 'replicador123';
    END IF;
END;
$$;