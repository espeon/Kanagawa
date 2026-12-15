use std::io::Cursor;
use std::path::PathBuf;
use std::sync::Mutex;
use std::time::UNIX_EPOCH;

use pocket_tts::{ModelState, TTSModel};

uniffi::include_scaffolding!("pocket_tts");

const CONFIG_YAML: &[u8] =
    include_bytes!("../../babybird-pocket-tts/crates/pocket-tts/config/b6369a24.yaml");

pub fn version() -> String {
    env!("CARGO_PKG_VERSION").to_string()
}

#[derive(Debug, thiserror::Error)]
pub enum PocketTTSError {
    #[error("Model is not loaded")]
    ModelNotLoaded,
    #[error("Failed to load model: {0}")]
    ModelLoadFailed(String),
    #[error("Inference failed: {0}")]
    InferenceFailed(String),
    #[error("I/O error: {0}")]
    IoError(String),
}

pub struct SynthesisResult {
    pub audio_data: Vec<u8>,
    pub sample_rate: u32,
    pub channels: u32,
    pub duration_seconds: f64,
}

struct CachedVoice {
    key: String,
    state: ModelState,
}

struct EngineState {
    model: Option<TTSModel>,
    cached_voice: Option<CachedVoice>,
}

pub struct PocketTTSEngine {
    inner: Mutex<EngineState>,
}

impl PocketTTSEngine {
    pub fn new(model_path: String) -> Result<Self, PocketTTSError> {
        let dir = PathBuf::from(&model_path);
        let weights_path = dir.join("model.safetensors");
        let tokenizer_path = dir.join("tokenizer.model");

        if !weights_path.exists() {
            return Err(PocketTTSError::IoError(format!(
                "Missing model.safetensors at {}",
                weights_path.display()
            )));
        }
        if !tokenizer_path.exists() {
            return Err(PocketTTSError::IoError(format!(
                "Missing tokenizer.model at {}",
                tokenizer_path.display()
            )));
        }

        let model = TTSModel::load_from_local_files(
            CONFIG_YAML,
            &weights_path,
            &tokenizer_path,
            0.7,
        )
        .map_err(|e| PocketTTSError::ModelLoadFailed(e.to_string()))?;

        Ok(Self {
            inner: Mutex::new(EngineState {
                model: Some(model),
                cached_voice: None,
            }),
        })
    }

    pub fn is_ready(&self) -> bool {
        self.inner
            .lock()
            .map(|guard| guard.model.is_some())
            .unwrap_or(false)
    }

    pub fn synthesize_with_voice_file(
        &self,
        text: String,
        voice_file_path: String,
    ) -> Result<SynthesisResult, PocketTTSError> {
        let mut guard = self
            .inner
            .lock()
            .map_err(|_| PocketTTSError::InferenceFailed("Engine lock poisoned".into()))?;

        let cache_key = format!("prompt:{}", voice_file_path);
        let need_rebuild = guard
            .cached_voice
            .as_ref()
            .map(|c| c.key != cache_key)
            .unwrap_or(true);

        if need_rebuild {
            let model = guard
                .model
                .as_ref()
                .ok_or(PocketTTSError::ModelNotLoaded)?;
            let state = model
                .get_voice_state_from_prompt_file(&voice_file_path)
                .map_err(|e| PocketTTSError::InferenceFailed(format!("Voice prompt error: {}", e)))?;
            guard.cached_voice = Some(CachedVoice {
                key: cache_key,
                state,
            });
        }

        Self::generate_wav_locked(&guard, &text)
    }

    pub fn synthesize_with_reference_wav(
        &self,
        text: String,
        wav_path: String,
    ) -> Result<SynthesisResult, PocketTTSError> {
        let mut guard = self
            .inner
            .lock()
            .map_err(|_| PocketTTSError::InferenceFailed("Engine lock poisoned".into()))?;

        let mtime_nanos = std::fs::metadata(&wav_path)
            .and_then(|m| m.modified())
            .ok()
            .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
            .map(|d| d.as_nanos())
            .unwrap_or(0);
        let cache_key = format!("wav:{}:{}", wav_path, mtime_nanos);

        let need_rebuild = guard
            .cached_voice
            .as_ref()
            .map(|c| c.key != cache_key)
            .unwrap_or(true);

        if need_rebuild {
            let model = guard
                .model
                .as_ref()
                .ok_or(PocketTTSError::ModelNotLoaded)?;
            let state = model
                .get_voice_state(&wav_path)
                .map_err(|e| {
                    PocketTTSError::InferenceFailed(format!(
                        "Voice cloning failed (ensure full voice-cloning weights are installed): {}",
                        e
                    ))
                })?;
            guard.cached_voice = Some(CachedVoice {
                key: cache_key,
                state,
            });
        }

        Self::generate_wav_locked(&guard, &text)
    }

    pub fn unload(&self) {
        if let Ok(mut guard) = self.inner.lock() {
            guard.cached_voice = None;
            guard.model = None;
        }
    }

    fn generate_wav_locked(
        guard: &EngineState,
        text: &str,
    ) -> Result<SynthesisResult, PocketTTSError> {
        let model = guard.model.as_ref().ok_or(PocketTTSError::ModelNotLoaded)?;
        let voice = guard
            .cached_voice
            .as_ref()
            .ok_or(PocketTTSError::InferenceFailed("Voice state missing".into()))?;

        let audio = model
            .generate(text, &voice.state)
            .map_err(|e| PocketTTSError::InferenceFailed(e.to_string()))?;

        let sample_rate = model.sample_rate as u32;
        let dims = audio.dims();
        let channels = dims.first().copied().unwrap_or(1) as u32;
        let samples = dims.get(1).copied().unwrap_or(0);
        let duration_seconds = if sample_rate > 0 {
            samples as f64 / sample_rate as f64
        } else {
            0.0
        };

        let mut wav_bytes = Vec::new();
        pocket_tts::audio::write_wav_to_writer(&mut Cursor::new(&mut wav_bytes), &audio, sample_rate)
            .map_err(|e| PocketTTSError::InferenceFailed(format!("WAV encode failed: {}", e)))?;

        Ok(SynthesisResult {
            audio_data: wav_bytes,
            sample_rate,
            channels,
            duration_seconds,
        })
    }
}
