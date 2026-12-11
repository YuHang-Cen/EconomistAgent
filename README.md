# Economist Agent

Economist Agent turns an economist's books and papers into a reusable **methodology snapshot**, then applies those methods to new questions—like asking how Keynes would analyze AI-driven job displacement. Instead of retrieving raw text snippets like standard RAG, it selects the relevant analytical skills and attaches a **Methodological Footprint** tracing every answer back to its source chapters.

[Inside the workbench](#inside-the-workbench) · [How it works](#how-it-works) · [Quick start](#quick-start) · [Case study](#case-study-ai-investment-and-employment) · [Local setup guide](docs/local-setup.md) · [Citation](#paper-and-citation)

## Live demo

[![Economist Agent welcome screen with the Start Exploration button](docs/images/static-demo.png)](https://yuhang-cen.github.io/EconomistAgent/)

*Click the screenshot to open the demo, then choose **Start Exploration** to read Keynes's analysis of China's AI investment boom and employment weakness.*

## What you can do

| Workspace | What you do |
| --- | --- |
| **Archive** | Create economist profiles and upload their PDF, Markdown, or EPUB writings. |
| **Segment** | Check chapter boundaries and review or clean up the text chunks in each chapter. |
| **Methodology** | Build or update an economist's skill snapshot, and inspect each skill's summary, when to use it, and which chapter it came from. |
| **Analysis** | Ask a new question or open a saved answer, and check the **Methodological Footprint** showing which skills shaped the response. |

## Inside the workbench

Follow one workflow across four views, from uploading books to tracing the skills behind an answer. Click a screenshot to enlarge it.

<table>
  <tr>
    <td width="50%" valign="top">
      <a href="docs/images/workbench-archive.png"><img src="docs/images/workbench-archive.png" alt="Archive workspace displaying J. M. Keynes, M. Friedman, and F. A. Hayek alongside the Quick Import panel" width="100%" /></a><br />
      <strong>1. Archive</strong> — Manage economists and upload PDF, Markdown, or EPUB files.
    </td>
    <td width="50%" valign="top">
      <a href="docs/images/workbench-segment.png"><img src="docs/images/workbench-segment.png" alt="Segment workspace displaying Keynes Chapter 19 Changes in Money-Wages with 63 blocks and 7,943 words" width="100%" /></a><br />
      <strong>2. Segment</strong> — Review chapter boundaries and numbered text chunks (Keynes Ch. 19: 63 blocks).
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <a href="docs/images/workbench-methodology.png"><img src="docs/images/workbench-methodology.png" alt="Methodology workspace tracing Structural Critique and Comparative Policy Analysis and its four sub-skills to Chapter 19" width="100%" /></a><br />
      <strong>3. Methodology</strong> — Browse main skills, linked sub-skills, usage guidance, and source chapters.
    </td>
    <td width="50%" valign="top">
      <a href="docs/images/workbench-analysis.png"><img src="docs/images/workbench-analysis.png" alt="Analysis workspace displaying The Fallacy of Technological Unemployment as a Sectoral Problem with its Methodological Footprint" width="100%" /></a><br />
      <strong>4. Analysis</strong> — Read generated answers alongside the <strong>Methodological Footprint</strong> behind them.
    </td>
  </tr>
</table>

## How it works

Economist Agent builds an economist's methods before applying them to new questions.

![End-to-end Economist Agent workflow from document parsing and dual-faceted methodology extraction to skill selection and controlled answering](docs/images/workflow.png)

1. **Parse the texts.** Books and papers (PDF, Markdown, or EPUB) are split into chapters and smaller chunks. Chapters keep full arguments intact, while chunks keep extraction manageable.
2. **Extract methods and build a snapshot.** For each chunk, the system pulls out two kinds of information:
   - **MethodPatterns** — *how* the argument works (**Action Sequence**, **Method Program**, and a **Normalized Pattern** label).
   - **MethodSignals** — *when* the method applies (**Analytical Perspective**, **Time Orientation**, and **System Scope**).

   Chunk results within each chapter are combined into one **Main Skill**, while recurring steps are grouped into linked **Sub-Skills**. Together, they are saved in a versioned **Methodology Snapshot** that updates incrementally as you add more texts.
3. **Select skills and answer.** For a new question, the system shortlists relevant main skills, uses an LLM to pick and verify the best matches, and passes **only the selected skills and sub-skills**—never raw book passages—into answer generation. Every answer logs its selection as a **Methodological Footprint**.

## Quick start

Run the app locally in development mode with Python 3.11 (via `uv`), Node.js 20+, npm, and GNU Make 4.0+. See the [local setup guide](docs/local-setup.md#prerequisites) for Ubuntu, macOS, Windows, and WSL setup.

```bash
git clone https://github.com/YuHang-Cen/EconomistAgent.git
cd EconomistAgent
make install
make dev
```

Open [http://127.0.0.1:3000](http://127.0.0.1:3000) in a desktop browser (backend health check: [http://127.0.0.1:8000/health](http://127.0.0.1:8000/health)). Press `Ctrl+C` in the terminal to stop both services.

### Try the bundled demo (no API key needed)

On a fresh checkout, startup loads demo data from `backend/demo_storage/` for three economists—**J. M. Keynes**, **F. A. Hayek**, and **M. Friedman**—so you can browse existing snapshots and answers right away without an API key:

1. Click **Start Exploration**, then open **Analysis**.
2. Expand **J. M. Keynes** in the sidebar and open the saved question starting with **How should we understand the problem of job** (*The Fallacy of Technological Unemployment as a Sectoral Problem*).
3. Check its **Methodological Footprint**. Then open **Methodology** → **J. M. Keynes** → *The General Theory of Employment, Interest, and Money* → **19. CHANGES IN MONEY-WAGES** to see the source skill, and **Segment** to read the Chapter 19 chunks behind it.

### Ask a new question or generate skills

1. Add `DEEPSEEK_API_KEY` to `backend/.env` and restart `make dev`.
2. In **Analysis**, click **New Analysis**, pick an economist (e.g., **J. M. Keynes**), enter your question in **Define Query**, and click **Generate Article**.
3. Once it finishes, read the answer and check the skills listed in its **Methodological Footprint**.

The same key is used to generate or update skills in **Methodology**.

## Case study: AI investment and employment

In the paper, we test how well Keynes's framework transfers to a modern scenario: AI investment and productivity are booming in China and liquidity is ample, yet households save more, non-AI investment slows, and overall consumption and employment fall.

Using a frozen snapshot of Keynes's *The General Theory of Employment, Interest, and Money* (**19 main skills** and **57 sub-skills** built over four runs), we compare Economist Agent against asking the same model (`deepseek-v4-flash`) directly with only the question and Keynes's name.

In the live demo, choose **Start Exploration** to open *The AI Boom and the General Slump: An Effective-Demand Reading*. In the bundled local app, find it under **Analysis → J. M. Keynes** by selecting the question starting with **Following China’s large-scale adoption of generative AI**. This saved answer comes from a separate run using the demo's four-chapter snapshot (Chapters 4, 7, 15, and 19).

### Selected Keynesian skills

| Source chapter | What it explains in this scenario |
| --- | --- |
| **Chapter 3 · Effective demand** | Why weaker sales expectations and spending can cut jobs even as productive capacity grows. |
| **Chapter 8 · The consumption function** | How job anxiety and precautionary saving drag down household consumption. |
| **Chapter 15 · Monetary transmission constraints** | Why abundant liquidity can still fail to lift investment outside the AI sector. |

### Comparison with direct generation

Both runs point to weak aggregate demand, but skill-guided answering improves on direct prompting in three clear ways:

| What differs | Economist Agent (Skill-Guided) | Direct Generation (Question + Name Only) |
| --- | --- | --- |
| **Sticking to the scenario** | Works directly from the facts given in the prompt. | Adds unstated assumptions (e.g., bank risk aversion or small-firm credit limits). |
| **Keynesian reasoning** | Ties job anxiety, sales expectations, and liquidity directly to Keynesian mechanisms. | Drifts into generic AI talking points like inequality or retraining. |
| **Traceable policy advice** | Backs its policy priorities (consumption support, social safety nets, public investment) with an inspectable Methodological Footprint. | Gives policy advice with no clear link to specific chapters or frameworks. |

## System architecture

| Path | Role |
| --- | --- |
| [frontend/](frontend/) | React + Vite web app (**Archive**, **Segment**, **Methodology**, and **Analysis** views). |
| [backend/app/api/](backend/app/api/) | FastAPI routes and schemas for authors, documents, snapshots, and background jobs. |
| [backend/app/services/](backend/app/services/) | Document parsing (PDF, Markdown, EPUB), method extraction, skill synthesis, selection, and answering. |
| [backend/app/prompts/](backend/app/prompts/) | English and Chinese prompt templates for extraction, synthesis, selection, and answering. |
| [backend/demo_storage/](backend/demo_storage/) | Bundled SQLite database and demo files for three economists loaded on first run. |
| [Makefile](Makefile) & [tests/](tests/) | Local dev commands (`make install`, `make dev`) and startup tests. |

## Troubleshooting and scope

- **Port 3000 or 8000 is already in use.** Stop whatever is using that port before running `make dev`.
- **Missing API key (`422 INVALID_ARGUMENT`).** Set `DEEPSEEK_API_KEY` in `backend/.env` and restart `make dev`. Saved snapshots and answers still work with an empty key.
- **No saved answers showing up.** Expand an economist (such as **J. M. Keynes**) in the **Analysis** sidebar. If your local data was changed, remove or reset `backend/storage/` to reload the bundled demo.

See the [local setup guide](docs/local-setup.md) for platform prerequisites, `.env` settings, and startup tests. Economist Agent is designed for single-user local demos with SQLite and runs one pipeline job at a time.

## Paper and citation

Yuhang Cen, Xiangheng Jin, Mengshi Chen, Yunjun Gao, Bolong Zheng, and Kai Wang. *Economist Agent: A Skill-Based Framework for Methodological Transfer from Economists' Corpora*.

```bibtex
@inproceedings{cen2027economist,
  title     = {Economist Agent: A Skill-Based Framework for Methodological Transfer from Economists' Corpora},
  author    = {Cen, Yuhang and Jin, Xiangheng and Chen, Mengshi and Gao, Yunjun and Zheng, Bolong and Wang, Kai},
  booktitle = {Lecture Notes in Computer Science (LNCS), Demo Track (Preprint)},
  year      = {2027},
  url       = {https://github.com/YuHang-Cen/EconomistAgent}
}
```
