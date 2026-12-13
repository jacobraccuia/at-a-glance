import { Router } from "express";
import { z } from "zod";
import { requireAuth } from "../middleware/requireAuth.js";
import { deleteFeedback, getAutoBuild, listFeedback, setAutoBuild, saveFeedback, startFeedback } from "../lib/features/requests.js";

export const feedbackRouter = Router();
feedbackRouter.use(requireAuth);

feedbackRouter.get("/", async (req, res) => {
  res.json(await listFeedback(req.session.userId!));
});

feedbackRouter.get("/settings", async (req, res) => {
  res.json({ autoBuild: await getAutoBuild(req.session.userId!) });
});

feedbackRouter.patch("/settings", async (req, res) => {
  const parsed = z.object({ autoBuild: z.boolean() }).safeParse(req.body);
  if (!parsed.success) return res.status(400).json({ error: "autoBuild must be true or false." });
  res.json({ autoBuild: await setAutoBuild(req.session.userId!, parsed.data.autoBuild) });
});

const saveSchema =z.object({
  text: z.string().trim().min(1).max(2000),
});

feedbackRouter.post("/", async (req, res) => {
  const parsed = saveSchema.safeParse(req.body);
  if (!parsed.success) return res.status(400).json({ error: "Write what you want Taskr to do." });
  const saved = await saveFeedback(req.session.userId!, parsed.data.text);
  if (!saved) return res.status(400).json({ error: "Write what you want Taskr to do." });
  res.status(201).json(saved);
});

feedbackRouter.post("/:id/start", async (req, res) => {
  const started = await startFeedback(req.session.userId!, req.params.id);
  if (!started) return res.status(404).json({ error: "Not found" });
  res.json(started);
});

feedbackRouter.delete("/:id", async (req, res) => {
  const result = await deleteFeedback(req.session.userId!, req.params.id);
  if (result === "missing") return res.status(404).json({ error: "Not found" });
  if (result === "busy") return res.status(409).json({ error: "It's still building. Delete it once it finishes." });
  res.status(204).end();
});
