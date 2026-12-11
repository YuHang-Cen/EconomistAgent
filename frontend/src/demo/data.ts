import type { AuthorVM, ChapterVM, DocumentVM, JobVM, SegmentVM } from "../api/types";

interface Manifest {
  authors: AuthorVM[];
  defaultAnswerId: string;
  jobOwners: Record<string, string>;
}

interface AuthorData {
  documents: DocumentVM[];
  chapters: ChapterVM[];
  jobs: JobVM[];
  outputs: Record<string, Record<string, unknown>>;
}

const base = `${import.meta.env.BASE_URL}demo/`;
const requests = new Map<string, Promise<unknown>>();

function readJson<T>(file: string): Promise<T> {
  const cached = requests.get(file);
  if (cached) return cached as Promise<T>;
  const request = fetch(`${base}${file}`, { cache: "no-cache" })
    .then((response) => {
      if (!response.ok) throw new Error(`Could not load ${file} (HTTP ${response.status}).`);
      return response.json();
    })
    .catch((error) => {
      requests.delete(file);
      throw error;
    });
  requests.set(file, request);
  return request;
}

export const readDemoManifest = () => readJson<Manifest>("index.json");
const readAuthor = (authorId: string) => readJson<AuthorData>(`${authorId}.json`);

export async function readDemoAuthors() {
  const { authors } = await readDemoManifest();
  return authors.map((author) => ({
    ...author,
    avatarUrl: author.avatarUrl ? `${base}${author.avatarUrl}` : null,
  }));
}

export async function readDemoDocuments(authorId: string) {
  return (await readAuthor(authorId)).documents;
}

export async function readDemoChapters(authorId: string, documentId: string) {
  return (await readAuthor(authorId)).chapters.filter((chapter) => chapter.documentId === documentId);
}

export async function readDemoSegments(authorId: string, documentId: string, chapterId: string) {
  const chapters = await readJson<Record<string, SegmentVM[]>>(`${authorId}-segments.json`);
  return (chapters[chapterId] || []).filter((segment) => segment.documentId === documentId);
}

export async function readDemoJobs(input: { authorId: string; jobType?: string; status?: string; limit?: number }) {
  const { jobs } = await readAuthor(input.authorId);
  const items = jobs.filter((job) =>
    (!input.jobType || job.jobType === input.jobType) && (!input.status || job.status === input.status),
  );
  return { items: items.slice(0, input.limit ?? items.length), nextCursor: null };
}

export async function readDemoOutputs(jobId: string) {
  const { jobOwners } = await readDemoManifest();
  const owner = jobOwners[jobId];
  if (!owner) throw new Error(`This demo does not include job ${jobId}.`);
  return (await readAuthor(owner)).outputs[jobId];
}
