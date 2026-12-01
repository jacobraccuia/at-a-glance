import "dotenv/config";
import { prisma } from "../db/client.js";
import { generateIngestToken, hashIngestToken } from "../lib/ingestToken.js";

const email = process.argv[2]?.trim();
if (!email) {
  console.error("usage: npm run ingest-token -- <account-email>");
  process.exit(1);
}

const user = await prisma.user.findFirst({
  where: { email: { equals: email, mode: "insensitive" } },
});
if (!user) {
  console.error(`No Taskr account for ${email}`);
  process.exit(1);
}

const token = generateIngestToken();
await prisma.ingestToken.create({
  data: {
    userId: user.id,
    tokenHash: hashIngestToken(token),
    label: "meeting-follow-through",
  },
});

process.stdout.write(`${token}\n`);
await prisma.$disconnect();
