# Robotcast 🤖🎙️

Robotcast is an **AI-powered daily tech podcast generator** built with Ruby on Rails.  
It automatically fetches technology news, generates a full podcast script using OpenAI, converts the script into speech, assembles the audio with transitions and riffs, and publishes episodes as a valid RSS feed ready for Spotify, Apple Podcasts, and other directories.

---

## ✨ Features
- **AI script generation** (OpenAI models, customizable prompts)
- **Text-to-Speech synthesis** (gpt-4o-mini-tts with multi-voice support)
- **Audio post-processing** (FFmpeg normalization, fades, riff intro/outro)
- **Podcast feed generation** (`/feed/robotcast.xml`, RSS 2.0 + iTunes extensions)
- **Episode storage** with Active Storage (local or cloud backends like S3)
- **Automated publishing** via background jobs

---

## 🛠️ Tech Stack
- **Ruby on Rails** 8
- **Active Storage** for audio file management
- **FFmpeg** for audio processing
- **PostgreSQL** database
- **Sidekiq** for background jobs
- **OpenAI API** (script + TTS)

---

## 🚀 Getting Started

### Prerequisites
- Ruby 3.2+
- Rails 8+
- PostgreSQL
- FFmpeg (`brew install ffmpeg` or `apt install ffmpeg`)
- OpenAI API key (`OPENAI_API_KEY`)

### Setup
```bash
git clone https://github.com/yourname/robotcast.git
cd robotcast

# Install gems
bundle install

# Setup DB
bin/rails db:setup

# Start services
bin/dev
```

🎧 Generating Episodes
1.	Run the background job:

```
bin/rails runner "BuildEpisodeJob.perform_now"
```

2.	Episodes are stored in /tmp/robotcast/episodes/YYYY-MM-DD
      and attached to the Episode model via Active Storage.
3.	RSS feed is available at:

```
https://yourdomain.com/feed/robotcast.xml
```


🧑‍💻 Development Notes
	•	Episodes are normalized to -19 LUFS (mono) with true peak -1 dBTP.
	•	TTS supports multi-speaker dialogues (Ada + Alan).
	•	Feed includes all metadata required by podcast directories.

📜 License

MIT License — feel free to use, fork, and contribute.

⸻

👨‍🚀 Author

Built with ❤️ and ☕ by Starwels.
