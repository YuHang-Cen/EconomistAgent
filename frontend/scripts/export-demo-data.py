"""Export the checked-in public demo records without starting the backend."""

import json
import shutil
import sqlite3
from contextlib import closing
from pathlib import Path

FRONTEND = Path(__file__).resolve().parents[1]
SOURCE = FRONTEND.parent / "backend" / "demo_storage"
DESTINATION = FRONTEND / ".demo-public" / "demo"
AUTHOR_NAMES = ("J. M. Keynes", "F. A. Hayek", "M. Friedman")
DEFAULT_ANSWER_ID = "fa354f22-fdc1-4180-b68a-7d21cd1f16ee"
SKILL_FILES = {
    "main_skill_json": "main_skill.json",
    "sub_skill_json": "sub_skill.json",
    "main_skills_md_json": "main_skills_md.json",
    "sub_skills_md_json": "sub_skills_md.json",
}


def camel_case(name):
    first, *parts = name.split("_")
    return first + "".join(part.title() for part in parts)


def serialize(row):
    return {camel_case(key): row[key] for key in row.keys()}


def write_json(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8"))


def source_contexts(main_skills, chapters, documents):
    book_titles = {document["documentId"]: document["bookTitle"] for document in documents}
    by_id = {chapter["chapterId"]: chapter for chapter in chapters}
    contexts = {}
    for skill in main_skills:
        section_id = skill["section_id"]
        chapter = by_id.get(section_id)
        if chapter is None:
            # Legacy snapshots used different chapter IDs. Match their saved title
            # only when it identifies a single current chapter for this author.
            title = " ".join(skill["section_title"].split()).casefold()
            matches = [ch for ch in chapters if " ".join(ch["chapterTitle"].split()).casefold() == title]
            if len(matches) != 1:
                raise ValueError(f"Cannot resolve chapter for skill {section_id}: {title}")
            chapter = matches[0]
        document_id = chapter["documentId"]
        contexts[section_id] = {
            "document_id": document_id,
            "book_title": book_titles[document_id],
            "chapter_title": chapter["chapterTitle"],
        }
    return contexts


def add_skill_sources(outputs, chapters, documents):
    main = outputs["main_skill_json"]["main_skills"]
    contexts = source_contexts(main, chapters, documents)
    for items in (main, outputs["main_skills_md_json"], outputs["sub_skill_json"]["sub_skills"], outputs["sub_skills_md_json"]):
        for item in items:
            section_id = item.get("section_id")
            if section_id in contexts:
                item.update(contexts[section_id])
                item["source_context"] = contexts[section_id]
    return contexts


def export_author(db, author):
    author_id = author["author_id"]
    folder = SOURCE / "authors" / author_id
    documents = []
    chapters = []
    for row in db.execute(
        "select document_id, author_id, book_title, pdf_uri, status from author_documents "
        "where author_id = ? order by created_at, document_id", (author_id,),
    ):
        doc = serialize(row)
        # The archive displays a filename. The local source machine path is unnecessary.
        doc["pdfUri"] = Path(doc["pdfUri"].replace("\\", "/")).name
        doc["documentKind"] = "book"
        documents.append(doc)
        chapters.extend(map(serialize, db.execute(
            "select chapter_id, document_id, chapter_title, order_index from document_chapters "
            "where document_id = ? and is_deleted = 0 order by order_index, chapter_id",
            (doc["documentId"],),
        )))
    snapshot = db.execute(
        "select snapshot_id from author_skill_snapshots where author_id = ? and is_latest = 1",
        (author_id,),
    ).fetchone()
    snapshot_dir = folder / "snapshots" / snapshot["snapshot_id"]
    skills = {kind: read_json(snapshot_dir / filename) for kind, filename in SKILL_FILES.items()}
    contexts = add_skill_sources(skills, chapters, documents)

    jobs = []
    outputs = {}
    for row in db.execute(
        "select job_id, author_id, document_id, job_type, status, current_stage, progress, query, "
        "error_message, created_at, updated_at, finished_at from pipeline_jobs where author_id = ? "
        "and status = 'success' and (job_type = 'author_answer' or "
        "(job_type = 'author_skills' and snapshot_id = ?)) order by created_at desc, job_id",
        (author_id, snapshot["snapshot_id"]),
    ):
        job = serialize(row)
        job.update(retryable=False, outputsReady=True)
        job_id = job["jobId"]
        if job["jobType"] == "author_answer":
            answer = read_json(folder / "answers" / job_id / "answer.json")
            selection = answer.get("selected_section_ids") or [answer.get("selected_section_id")]
            if not all(section_id in contexts for section_id in selection):
                raise ValueError(f"Answer {job_id} refers to an unavailable skill")
            answer.pop("api_base", None)
            outputs[job_id] = {"answer_json": answer}
        else:
            outputs[job_id] = skills
        jobs.append(job)

    segments = {}
    for chapter in chapters:
        chapter_id = chapter["chapterId"]
        segments[chapter_id] = list(map(serialize, db.execute(
            "select segment_id, document_id, chapter_id, chunk_id, content, order_index "
            "from document_segments where chapter_id = ? and is_deleted = 0 "
            "order by order_index, segment_id", (chapter_id,),
        )))
    write_json(DESTINATION / f"{author_id}.json", {"documents": documents, "chapters": chapters, "jobs": jobs, "outputs": outputs})
    write_json(DESTINATION / f"{author_id}-segments.json", segments)
    avatar, = sorted(folder.glob("avatar.*"))
    avatar_file = f"{author_id}{avatar.suffix}"
    shutil.copyfile(avatar, DESTINATION / avatar_file)
    return {
        "authorId": author_id,
        "authorName": author["author_name"],
        "school": author["school"],
        "language": author["language"],
        "avatarUrl": avatar_file,
        "manuscriptsCount": len(documents),
    }, jobs


def main():
    manifest = {"authors": [], "jobOwners": {}}
    db_url = SOURCE.joinpath("app.db").as_uri() + "?mode=ro&immutable=1"
    with closing(sqlite3.connect(db_url, uri=True)) as db:
        db.row_factory = sqlite3.Row
        for name in AUTHOR_NAMES:
            row, = db.execute("select * from authors where author_name = ?", (name,)).fetchall()
            author, jobs = export_author(db, row)
            manifest["authors"].append(author)
            manifest["jobOwners"].update((job["jobId"], author["authorId"]) for job in jobs)
    if manifest["jobOwners"].get(DEFAULT_ANSWER_ID) != manifest["authors"][0]["authorId"]:
        raise ValueError(f"Default answer is missing: {DEFAULT_ANSWER_ID}")
    manifest["defaultAnswerId"] = DEFAULT_ANSWER_ID
    write_json(DESTINATION / "index.json", manifest)


if __name__ == "__main__":
    main()
