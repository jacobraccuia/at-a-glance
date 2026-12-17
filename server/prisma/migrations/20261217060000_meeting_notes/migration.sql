-- Non-task mentions from a meeting (decisions, ideas, FYIs), kept with the meeting instead of the review queue.
ALTER TABLE "SourceRecord" ADD COLUMN "meetingNotes" JSONB;
