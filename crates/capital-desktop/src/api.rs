//! Calls from the window: a name and JSON arguments in, JSON out.

use capital_ffi::CapitalError;
use serde::de::DeserializeOwned;
use serde::Serialize;
use serde_json::Value;

/// An error as the window shows it: what kind, and its words. A call's
/// error reaches the window in plain words (`Desktop::call`), its technical
/// text in `detail`.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct ApiError {
    /// `invalid`, `authentication`, `network`, `storage` or `unknown_call`.
    pub kind: String,
    pub message: String,
    /// The technical text behind a plain message (the dialog's Details),
    /// when there is one.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub detail: Option<String>,
}

impl ApiError {
    pub fn invalid(message: impl Into<String>) -> Self {
        ApiError { kind: "invalid".into(), message: message.into(), detail: None }
    }
}

impl From<CapitalError> for ApiError {
    fn from(e: CapitalError) -> Self {
        let kind = match &e {
            CapitalError::Invalid { .. } => "invalid",
            CapitalError::Authentication { .. } => "authentication",
            CapitalError::Network { .. } => "network",
            CapitalError::Storage { .. } => "storage",
        };
        ApiError { kind: kind.into(), message: e.to_string(), detail: None }
    }
}

impl std::fmt::Display for ApiError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(&self.message)
    }
}

/// The argument `name`, absent read as `null` (so `Option`s may be left out).
pub fn arg<T: DeserializeOwned>(args: &Value, name: &str) -> Result<T, ApiError> {
    let v = args.get(name).cloned().unwrap_or(Value::Null);
    serde_json::from_value(v).map_err(|e| ApiError::invalid(format!("argument `{name}`: {e}")))
}

pub fn ok<T: Serialize>(v: T) -> Result<Value, ApiError> {
    serde_json::to_value(v).map_err(|e| ApiError::invalid(e.to_string()))
}
