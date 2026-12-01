declare namespace Express {
  interface Request {
    ingestUserId?: string;
    ingestTokenId?: string;
  }
}
