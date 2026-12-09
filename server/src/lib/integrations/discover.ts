import { prisma } from "../../db/client.js";
import { adapterFor } from "./adapters.js";
import { enqueueSourceJob } from "./queue.js";
import { onOrAfterDay } from "../timezone.js";

export async function scanHistory(
  provider: string,
  connectionId: string,
  apiKey: string,
  from: string | undefined,
  timeZone: string,
  pageLimit = 4
) {
  const adapter = adapterFor(provider);
  const connection = await prisma.integrationConnection.findUnique({
    where: { id: connectionId },
    select: { allowSharedMeetings: true },
  });
  const allowShared = connection?.allowSharedMeetings ?? false;
  let cursor: string | undefined;
  for (let page = 0; page < pageLimit; page += 1) {
    const result = await adapter.discoverPage(apiKey, { cursor, from, limit: 50 });
    for (const item of result.items) {
      if (!item.providerObjectId) continue;
      if (item.ownership && item.ownership !== "owned" && !allowShared) continue;
      const started = item.startedAt ? new Date(item.startedAt) : null;
      const kept = Boolean(started && onOrAfterDay(started, timeZone));
      const source = await prisma.sourceRecord.upsert({
        where: {
          connectionId_providerObjectId: {
            connectionId,
            providerObjectId: item.providerObjectId,
          },
        },
        create: {
          connectionId,
          providerObjectId: item.providerObjectId,
          processingState: kept ? "queued" : "excluded",
          exclusionState: kept ? null : "before_dec_1",
          eligibleTitle: kept ? item.title ?? null : null,
          startedAt: started,
        },
        update: {},
      });
      if (!kept) {
        if (source.processingState !== "excluded") {
          await prisma.sourceRecord.update({
            where: { id: source.id },
            data: { processingState: "excluded", exclusionState: "before_dec_1", eligibleTitle: null },
          });
        }
        continue;
      }
      if (source.processingState === "processed" || source.processingState === "excluded") continue;
      const job = await prisma.processingJob.findFirst({
        where: { sourceId: source.id },
        select: { id: true },
      });
      if (!job) await enqueueSourceJob({ connectionId, sourceId: source.id });
    }
    if (!result.nextCursor) break;
    cursor = result.nextCursor;
  }
  await prisma.integrationConnection.update({
    where: { id: connectionId },
    data: { discoveryWatermark: new Date(), discoveryCursor: null },
  });
}
