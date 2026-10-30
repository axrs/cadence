-- The table of the notes. Flyway applies each file of this folder once, in the sequence of its version.
-- To change the table, add a new file with the next version, for example V2__note_tags.sql. Do not change this file.
CREATE TABLE notes (
  note_id text PRIMARY KEY,
  title text NOT NULL,
  body text NOT NULL
);
