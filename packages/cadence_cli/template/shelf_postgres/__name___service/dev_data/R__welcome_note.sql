-- The data of the dev database only. `compose.yaml` gives this folder to Flyway; a production database does not get it.
-- Flyway applies a file that starts with R__ again each time that the file changes.
INSERT INTO notes (note_id, title, body)
VALUES ('nte_1', 'Welcome', 'This note comes from dev_data.')
ON CONFLICT (note_id) DO NOTHING;
