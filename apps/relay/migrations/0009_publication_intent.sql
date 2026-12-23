-- Acknowledged create intent survives claim expiry and recovery on another device.
-- Contains only a random operation identifier, never lecture or Notion content.
ALTER TABLE processing_claims ADD COLUMN publication_intent TEXT;
ALTER TABLE account_processing_claims ADD COLUMN publication_intent TEXT;
