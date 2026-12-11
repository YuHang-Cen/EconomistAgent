import { apiRequest, getApiBaseUrl } from "./client";
import { READ_ONLY_DEMO } from "../config/ui";
import {
  readDemoAuthors,
  readDemoChapters,
  readDemoDocuments,
  readDemoJobs,
  readDemoOutputs,
  readDemoSegments,
} from "../demo/data";
import type {
  AuthorVM,
  ChapterVM,
  DocumentVM,
  JobListVM,
  JobVM,
  OutputContentVM,
  OutputTypeVM,
  SegmentVM,
} from "./types";

export function listAuthors(): Promise<AuthorVM[]> {
  if (READ_ONLY_DEMO) return readDemoAuthors();
  return apiRequest<AuthorVM[]>("/authors");
}

export function createAuthor(input: {
  authorName: string;
  language: "english" | "chinese";
  avatarUrl?: string;
}): Promise<AuthorVM> {
  return apiRequest<AuthorVM>("/authors", {
    method: "POST",
    body: JSON.stringify(input),
  });
}

export function updateAuthor(
  authorId: string,
  input: { authorName: string }
): Promise<AuthorVM> {
  return apiRequest<AuthorVM>(`/authors/${authorId}`, {
    method: "PATCH",
    body: JSON.stringify(input),
  });
}

export async function uploadAuthorAvatar(input: {
  authorId: string;
  file: File;
}): Promise<AuthorVM> {
  const formData = new FormData();
  formData.set("file", input.file);
  return apiRequest<AuthorVM>(`/authors/${input.authorId}/avatar/upload`, {
    method: "POST",
    body: formData,
    headers: {},
  });
}

export function deleteAuthor(authorId: string): Promise<{ deleted: true }> {
  return apiRequest<{ deleted: true }>(`/authors/${authorId}`, {
    method: "DELETE",
  });
}

export function listDocuments(authorId: string): Promise<DocumentVM[]> {
  if (READ_ONLY_DEMO) return readDemoDocuments(authorId);
  return apiRequest<DocumentVM[]>(`/authors/${authorId}/documents`);
}

export function uploadDocument(input: {
  authorId: string;
  bookTitle: string;
  documentKind?: "book" | "paper";
  pdfUri: string;
}): Promise<{ documentId: string; reloadJobId: string; documentKind: string }> {
  return apiRequest<{ documentId: string; reloadJobId: string; documentKind: string }>(
    `/authors/${input.authorId}/documents`,
    {
      method: "POST",
      body: JSON.stringify({
        bookTitle: input.bookTitle,
        documentKind: input.documentKind,
        pdfUri: input.pdfUri,
      }),
    }
  );
}

export async function uploadDocumentFile(input: {
  authorId: string;
  bookTitle: string;
  documentKind: "book" | "paper";
  file: File;
}): Promise<{ documentId: string; reloadJobId: string; documentKind: string }> {
  const formData = new FormData();
  formData.set("bookTitle", input.bookTitle);
  formData.set("documentKind", input.documentKind);
  formData.set("file", input.file);
  return apiRequest<{ documentId: string; reloadJobId: string; documentKind: string }>(
    `/authors/${input.authorId}/documents/upload`,
    {
      method: "POST",
      body: formData,
      headers: {},
    }
  );
}

export function reloadDocument(
  authorId: string,
  documentId: string
): Promise<{ reloadJobId: string }> {
  return apiRequest<{ reloadJobId: string }>(
    `/authors/${authorId}/documents/${documentId}/reload`,
    {
      method: "POST",
    }
  );
}

export function deleteDocument(
  authorId: string,
  documentId: string
): Promise<{ deleted: true; authorId: string; documentId: string }> {
  return apiRequest<{ deleted: true; authorId: string; documentId: string }>(
    `/authors/${authorId}/documents/${documentId}`,
    {
      method: "DELETE",
    }
  );
}

export function listChapters(authorId: string, documentId: string): Promise<ChapterVM[]> {
  if (READ_ONLY_DEMO) return readDemoChapters(authorId, documentId);
  return apiRequest<ChapterVM[]>(`/authors/${authorId}/documents/${documentId}/chapters`);
}

export function listSegments(
  authorId: string,
  documentId: string,
  chapterId: string
): Promise<SegmentVM[]> {
  if (READ_ONLY_DEMO) return readDemoSegments(authorId, documentId, chapterId);
  return apiRequest<SegmentVM[]>(
    `/authors/${authorId}/documents/${documentId}/chapters/${chapterId}/segments`
  );
}

export function deleteChapter(
  authorId: string,
  documentId: string,
  chapterId: string
): Promise<{ deleted: true }> {
  return apiRequest<{ deleted: true }>(
    `/authors/${authorId}/documents/${documentId}/chapters/${chapterId}`,
    {
      method: "DELETE",
    }
  );
}

export function deleteSegment(
  authorId: string,
  documentId: string,
  segmentId: string
): Promise<{ deleted: true }> {
  return apiRequest<{ deleted: true }>(
    `/authors/${authorId}/documents/${documentId}/segments/${segmentId}`,
    {
      method: "DELETE",
    }
  );
}

export function createSkillsJob(authorId: string): Promise<{ jobId: string }> {
  return apiRequest<{ jobId: string }>(`/authors/${authorId}/jobs/skills`, {
    method: "POST",
  });
}

export function deleteMainSkillSection(
  authorId: string,
  sectionId: string
): Promise<{ deleted: true; authorId: string; sectionId: string }> {
  return apiRequest<{ deleted: true; authorId: string; sectionId: string }>(
    `/authors/${authorId}/skills/sections/${encodeURIComponent(sectionId)}`,
    {
      method: "DELETE",
    }
  );
}

export function createAnswerJob(input: {
  authorId: string;
  query: string;
}): Promise<{ jobId: string }> {
  return apiRequest<{ jobId: string }>(`/authors/${input.authorId}/jobs/answer`, {
    method: "POST",
    body: JSON.stringify({
      query: input.query,
    }),
  });
}

export function deleteAuthorAnswerJob(
  authorId: string,
  jobId: string
): Promise<{ deleted: true; authorId: string; jobId: string }> {
  return apiRequest<{ deleted: true; authorId: string; jobId: string }>(
    `/authors/${authorId}/jobs/answer/${jobId}`,
    {
      method: "DELETE",
    }
  );
}

export function listAuthorJobs(input: {
  authorId: string;
  jobType?: string;
  status?: string;
  limit?: number;
  cursor?: string;
}): Promise<JobListVM> {
  if (READ_ONLY_DEMO) return readDemoJobs(input);
  const params = new URLSearchParams();
  if (input.jobType) params.set("jobType", input.jobType);
  if (input.status) params.set("status", input.status);
  if (typeof input.limit === "number") params.set("limit", String(input.limit));
  if (input.cursor) params.set("cursor", input.cursor);
  const query = params.toString();
  return apiRequest<JobListVM>(
    `/authors/${input.authorId}/jobs${query ? `?${query}` : ""}`
  );
}

export function getJob(jobId: string): Promise<JobVM> {
  return apiRequest<JobVM>(`/jobs/${jobId}`);
}

export function retryJob(jobId: string): Promise<JobVM> {
  return apiRequest<JobVM>(`/jobs/${jobId}/retry`, { method: "POST" });
}

export function cancelJob(jobId: string): Promise<JobVM> {
  return apiRequest<JobVM>(`/jobs/${jobId}/cancel`, { method: "POST" });
}

export function listOutputs(jobId: string): Promise<OutputTypeVM[]> {
  if (READ_ONLY_DEMO) return readDemoOutputs(jobId).then((outputs) => Object.keys(outputs).map((type) => ({ type })));
  return apiRequest<OutputTypeVM[]>(`/jobs/${jobId}/outputs`);
}

export function getOutput(jobId: string, outputType: string): Promise<OutputContentVM> {
  if (READ_ONLY_DEMO) {
    return readDemoOutputs(jobId).then((outputs) => {
      if (!Object.hasOwn(outputs, outputType)) throw new Error(`Demo output is missing: ${outputType}.`);
      return { type: outputType, content: outputs[outputType] };
    });
  }
  return apiRequest<OutputContentVM>(`/jobs/${jobId}/outputs/${outputType}`);
}

export function resolvePublicAssetUrl(url: string | null | undefined): string | null {
  if (!url) return null;
  if (READ_ONLY_DEMO) return url;
  if (url.startsWith("http://") || url.startsWith("https://") || url.startsWith("data:")) {
    return url;
  }
  if (!url.startsWith("/")) {
    return url;
  }
  try {
    const api = new URL(getApiBaseUrl());
    return `${api.origin}${url}`;
  } catch {
    return url;
  }
}
