-- Journal: optional header layout per story ('' = full-width picture, 'split' = picture beside the title).
DO $$
BEGIN
  ALTER TABLE blog_posts ADD COLUMN hero_layout text NOT NULL DEFAULT '';
EXCEPTION WHEN duplicate_column THEN NULL;
END $$;
