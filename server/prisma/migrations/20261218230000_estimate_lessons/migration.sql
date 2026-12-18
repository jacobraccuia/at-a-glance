-- CreateTable
CREATE TABLE "EstimateLesson" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "phrase" TEXT NOT NULL,
    "minutes" INTEGER NOT NULL,
    "previous" INTEGER,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "EstimateLesson_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE INDEX "EstimateLesson_userId_updatedAt_idx" ON "EstimateLesson"("userId", "updatedAt");

-- CreateIndex
CREATE UNIQUE INDEX "EstimateLesson_userId_phrase_key" ON "EstimateLesson"("userId", "phrase");

-- AddForeignKey
ALTER TABLE "EstimateLesson" ADD CONSTRAINT "EstimateLesson_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

