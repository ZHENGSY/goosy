//! Zed language extension for Goosy (<https://github.com/ZHENGSY/goosy>).
//!
//! Goosy is a fork of Goose, and its compiler is its own language server:
//! `goosy lsp` speaks the Language Server Protocol on stdin/stdout. This
//! adapter finds the Goosy compiler, starts it with `lsp`, and forwards the
//! user's `lsp.goosy` settings.

use std::fs;

use zed_extension_api::{
    self as zed, serde_json, settings::LspSettings, LanguageServerId, Result, Worktree,
};

const LANGUAGE_SERVER_ID: &str = "goosy";

struct GoosyExtension {
    cached_binary_path: Option<String>,
}

struct GoosyBinary {
    path: String,
    args: Vec<String>,
    env: Vec<(String, String)>,
}

impl GoosyExtension {
    /// The compiler to start, the arguments to pass it, and the environment.
    ///
    /// The order is: the user's `lsp.goosy.binary.path`, then `goosy` on
    /// `$PATH`, then a Goosy compiler built inside the open workspace
    /// (`goosy/build/goosy`, or `build/goosy` when the workspace is the Goosy
    /// checkout itself). Any of those can be overridden with
    /// `lsp.goosy.binary.{path,arguments,env}` in Zed's settings.
    fn binary(
        &mut self,
        _language_server_id: &LanguageServerId,
        worktree: &Worktree,
    ) -> Result<GoosyBinary> {
        let mut arguments = None;
        let mut env_overrides = None;

        if let Ok(settings) = LspSettings::for_worktree(LANGUAGE_SERVER_ID, worktree) {
            if let Some(binary) = settings.binary {
                arguments = binary.arguments;
                env_overrides = binary.env;
                if let Some(path) = binary.path {
                    return Ok(GoosyBinary {
                        path,
                        args: arguments.unwrap_or_else(default_arguments),
                        env: base_environment(worktree, env_overrides),
                    });
                }
            }
        }

        let path = if let Some(path) = worktree.which("goosy") {
            path
        } else if let Some(path) = self.local_binary(worktree) {
            path
        } else if let Some(path) = self
            .cached_binary_path
            .as_ref()
            .filter(|path| fs::metadata(path).is_ok_and(|metadata| metadata.is_file()))
        {
            path.clone()
        } else {
            return Err(
                "There is no Goosy compiler to start the language server. Build it in this \
                 workspace (`goosy/build/goosy`), put `goosy` on your PATH, or set \
                 `lsp.goosy.binary.path` in Zed's settings."
                    .to_string(),
            );
        };

        Ok(GoosyBinary {
            path,
            args: arguments.unwrap_or_else(default_arguments),
            env: base_environment(worktree, env_overrides),
        })
    }

    /// Finds a Goosy compiler built inside the workspace (the Goosy source
    /// tree is usually opened as the workspace root, as a `goosy/`
    /// subdirectory of a larger workspace, or as a single file such as
    /// `goosy/samples/01_tour.goose`).
    ///
    /// The extension's WASI sandbox can only touch its own working directory,
    /// so existence is checked by the host through `Worktree::which`. With an
    /// absolute name it tests that exact path instead of searching `$PATH`.
    fn local_binary(&self, worktree: &Worktree) -> Option<String> {
        let root = worktree.root_path();
        let executable = if matches!(zed::current_platform().0, zed::Os::Windows) {
            "goosy.exe"
        } else {
            "goosy"
        };
        std::path::Path::new(&root)
            .ancestors()
            .take(4)
            .flat_map(|dir| {
                [
                    dir.join("build").join(executable),
                    dir.join("goosy").join("build").join(executable),
                ]
            })
            .find_map(|path| {
                let path = path.to_string_lossy().into_owned();
                worktree.which(&path).or_else(|| {
                    fs::metadata(&path)
                        .is_ok_and(|metadata| metadata.is_file())
                        .then_some(path)
                })
            })
    }
}

impl zed::Extension for GoosyExtension {
    fn new() -> Self {
        Self {
            cached_binary_path: None,
        }
    }

    fn language_server_command(
        &mut self,
        language_server_id: &LanguageServerId,
        worktree: &Worktree,
    ) -> Result<zed::Command> {
        let binary = self.binary(language_server_id, worktree)?;
        Ok(zed::Command {
            command: binary.path,
            args: binary.args,
            env: binary.env,
        })
    }

    /// `entryFiles` (absolute paths) tells the server which programs to analyze,
    /// so imported modules get the errors of the program that imports them. The
    /// user sets it in `lsp.goosy.initialization_options`; with none, the server
    /// analyzes each open file as a program of its own.
    fn language_server_initialization_options(
        &mut self,
        _language_server_id: &LanguageServerId,
        worktree: &Worktree,
    ) -> Result<Option<serde_json::Value>> {
        Ok(LspSettings::for_worktree(LANGUAGE_SERVER_ID, worktree)
            .ok()
            .and_then(|settings| settings.initialization_options))
    }
}

fn default_arguments() -> Vec<String> {
    vec!["lsp".to_string()]
}

/// The shell environment (so the Goosy compiler's `GOOSE_HOME`,
/// `GOOSE_STDLIB` and `PATH` from the user's shell reach the server), with
/// the user's own `binary.env` on top.
fn base_environment(
    worktree: &Worktree,
    overrides: Option<std::collections::HashMap<String, String>>,
) -> Vec<(String, String)> {
    let mut env = match zed::current_platform().0 {
        zed::Os::Mac | zed::Os::Linux => worktree.shell_env(),
        zed::Os::Windows => Vec::new(),
    };

    if let Some(overrides) = overrides {
        for (key, value) in overrides {
            if let Some(entry) = env.iter_mut().find(|(name, _)| name == &key) {
                entry.1 = value;
            } else {
                env.push((key, value));
            }
        }
    }

    env
}

zed::register_extension!(GoosyExtension);
