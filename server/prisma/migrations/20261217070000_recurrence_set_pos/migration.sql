-- Monthly repeats on the Nth weekday ("2nd Friday of each month").
ALTER TABLE "RecurrenceRule" ADD COLUMN "bySetPos" INTEGER;
