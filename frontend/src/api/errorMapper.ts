import { ApiClientError } from "./client";

export interface UiError {
  title: string;
  message: string;
  retryable: boolean;
}

export function englishUiMessage(message: string | null | undefined, fallback: string): string {
  return message?.trim() && !/\p{Script=Han}/u.test(message) ? message : fallback;
}

export function mapApiErrorToUi(error: unknown): UiError {
  if (!(error instanceof ApiClientError)) {
    return {
      title: "Unknown Error",
      message: englishUiMessage(error instanceof Error ? error.message : null, "Request failed. Please retry."),
      retryable: true,
    };
  }

  switch (error.code) {
    case "NETWORK_ERROR":
      return {
        title: "Network Error",
        message: "Backend not reachable yet. Please wait a few seconds and retry.",
        retryable: true,
      };
    case "UNAUTHORIZED":
      return {
        title: "Unauthorized",
        message: "Check X-API-Key and backend API_KEY configuration.",
        retryable: false,
      };
    case "NOT_FOUND":
      return {
        title: "Not Found",
        message: englishUiMessage(error.message, "The requested resource does not exist."),
        retryable: false,
      };
    case "TASK_CONFLICT":
      return {
        title: "Task Conflict",
        message: englishUiMessage(error.message, "Current task state does not allow this operation."),
        retryable: true,
      };
    case "INVALID_ARGUMENT":
      if (/missing model api key|DEEPSEEK_API_KEY/i.test(error.message)) {
        return {
          title: "Model API Key Missing",
          message:
            "Ask the administrator to configure DEEPSEEK_API_KEY in backend/.env before creating skills or answer jobs.",
          retryable: false,
        };
      }
      return {
        title: "Invalid Request",
        message: englishUiMessage(error.message, "Check request parameters and retry."),
        retryable: false,
      };
    default:
      if (error.status === 502 || error.status === 503 || error.status === 504) {
        return {
          title: "Backend Starting",
          message: "Backend is still starting up. Please retry in a few seconds.",
          retryable: true,
        };
      }
      return {
        title: "Server Error",
        message: englishUiMessage(error.message, "Backend internal error. Please retry later."),
        retryable: true,
      };
  }
}
