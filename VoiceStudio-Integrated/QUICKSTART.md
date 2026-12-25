# VoiceStudio Integrated - دليل البدء السريع

## التثبيت والتشغيل الفوري

### أولاً: أنشئ مفتاح الـ API 🔑

لا يعمل الخادم بدون مفتاح، وكل طلب يحتاج إليه.

```bash
# 1. انسخ ملف الإعدادات
cp .env.example .env

# 2. أنشئ مفتاحاً
python -c "import secrets; print(secrets.token_urlsafe(32))"

# 3. ضع المفتاح في ملف .env
# VOICESTUDIO_API_KEY=YOUR_API_KEY
```

> ⚠️ لا تشارك المفتاح ولا ترفع ملف `.env` إلى Git.

---

### الطريقة 1️⃣: Docker (الأسهل)

```bash
# بناء الـ image
docker build -t voicestudio .

# تشغيل الحاوية
docker run --env-file .env -p 8000:8000 -v "$(pwd)/voices:/app/voices" voicestudio

# أو باستخدام Docker Compose
docker-compose up
```

زيارة: `http://localhost:8000/docs` (Swagger API)، ثم اضغط **Authorize** وأدخل المفتاح لتجربة الطلبات.

---

### الطريقة 2️⃣: التثبيت المحلي

```bash
# 1. إنشاء بيئة افتراضية
python -m venv venv
source venv/bin/activate  # Linux/Mac
# أو
venv\Scripts\activate  # Windows

# 2. تثبيت المكتبات
pip install -r requirements.txt

# 3. تشغيل الخادم
python api_server.py

# 4. اختبار الـ API
curl http://localhost:8000/health
```

---

## الاستخدام السريع

### 1️⃣ تحويل صوت إلى نص
```python
import requests

with open("audio.wav", "rb") as f:
    response = requests.post(
        "http://localhost:8000/transcribe",
        headers={"X-API-Key": "YOUR_API_KEY"},
        files={"file": f},
        params={"language": "ar"}
    )
    print(response.json())
```

### 2️⃣ تحويل نص إلى صوت
```bash
curl -X POST "http://localhost:8000/synthesize?text=السلام عليكم&language=ar" \
     -H "X-API-Key: YOUR_API_KEY" \
     --output output.wav
```

### 3️⃣ محادثة كاملة
```python
import requests

with open("audio.wav", "rb") as f:
    response = requests.post(
        "http://localhost:8000/conversation",
        headers={"X-API-Key": "YOUR_API_KEY"},
        files={"file": f}
    )
    result = response.json()
    print(f"User: {result['user_input']}")
    print(f"Bot: {result['bot_response']}")
```

### 4️⃣ الاستخدام من Python
```python
from client_example import VoiceStudioClient

client = VoiceStudioClient()  # يقرأ المفتاح من ملف .env

# تحويل صوت
result = client.transcribe_file("audio.wav", language="ar")
print(result["text"])

# تحويل نص
client.text_to_speech("السلام عليكم", language="ar")

# الحصول على اللغات المدعومة
langs = client.get_supported_languages()
print(langs)
```

---

## الميزات الرئيسية

| الميزة | الوصف | الحالة |
|--------|-------|-------|
| 🎤 الاستماع | تحويل صوت لنص (Whisper) | ✅ جاهز |
| 🔊 التحدث | تحويل نص لصوت (Bark/TTS) | ✅ جاهز |
| 💬 المحادثة | محادثة كاملة ذكية | ✅ جاهز |
| 🌍 اللغات | العربية + 3 لغات أخرى (النطق العربي تجريبي) | ✅ جاهز |
| ⚡ الوقت الفعلي | WebSocket للمحادثة الفورية | ✅ جاهز |
| 📊 الأداء | تحسين بـ ONNX Runtime | ✅ جاهز |
| 🔄 الدفعات | معالجة عدة ملفات | ✅ جاهز |
| 📱 الأجهزة | دعم الهاتف والكمبيوتر | ✅ جاهز |

---

## 🖥️ واجهة الويب - Web app

تحتاج إلى Node.js 20 أو أحدث، وإلى الخادم يعمل على المنفذ 8000.

```bash
cd frontend
npm install
npm run dev
```

افتح `http://localhost:5173`، ثم من **Settings** أدخل `VOICESTUDIO_API_KEY` واضغط **Save key**. يبقى المفتاح محفوظاً في هذا المتصفح.

---

## API Endpoints

كل الطلبات تحتاج إلى المفتاح في ترويسة `X-API-Key`، ما عدا `/health` وصفحات التوثيق (`/docs` و `/redoc` و `/openapi.json`).

أكبر ملف يقبله الخادم 50 ميجابايت، ويمكن تغيير الحد بالمتغير `MAX_UPLOAD_MB` في ملف `.env`.

### Health Check
```
GET /health
```

### Transcribe Audio
```
POST /transcribe
- file: audio file
- language: ar/en/fr/es
```

### Synthesize Speech
```
POST /synthesize
- text: النص المراد تحويله
- language: ar/en/fr/es
```

> ⚠️ محرّك Bark لا يدعم العربية رسمياً، لذلك النطق العربي تجريبي وقد لا يكون مفهوماً. الإنجليزية والفرنسية والإسبانية مدعومة.

### Full Conversation
```
POST /conversation
- file: audio file
- language: ar/en/fr/es
```

### WebSocket Real-time
```
WS /ws/conversation
```

### Languages
```
GET /languages
```

### Stats
```
GET /stats
```

---

## الإعدادات المتقدمة

### تغيير جودة الصوت
```python
from core_engine import AudioConfig, OptimizedVoiceStudio

config = AudioConfig(quality="high", sample_rate=16000)
engine = OptimizedVoiceStudio(config)
```

### تفعيل GPU
في `.env`:
```
USE_GPU=true
DEVICE=cuda
```

### استخدام Rasa للحوار المتقدم
```bash
# Rasa غير مضمّن في requirements.txt: يحتاج بيئة منفصلة (Python 3.10 أو أقدم)
pip install rasa

# تشغيل Rasa
rasa run --enable-api

# تعديل .env
USE_RASA=true
RASA_SERVER_URL=http://localhost:5005
```

---

## استكشاف الأخطاء

### المشكلة: "Missing or wrong API key"
أرسل المفتاح الموجود في ملف `.env` في ترويسة `X-API-Key`.

### المشكلة: موقعك لا يستطيع الاتصال بالـ API من المتصفح
أضف عنوان الموقع إلى `CORS_ORIGINS` في ملف `.env`، ثم أعد تشغيل الخادم.

### المشكلة: "Models not loaded"
```bash
# الحل: تثبيت المكتبات مجدداً
pip install -r requirements.txt
```

### المشكلة: "CUDA out of memory"
```bash
# الحل: تقليل الجودة
# في .env: AUDIO_QUALITY=low
```

### المشكلة: بطء في الأداء
```bash
# الحل: استخدام النسخة المحسّنة
engine = OptimizedVoiceStudio()
result = await engine.transcribe_fast(audio_data)
```

---

## الملفات المهمة

| الملف | الوصف |
|------|-------|
| `core_engine.py` | محرك VoiceStudio الأساسي |
| `api_server.py` | خادم FastAPI |
| `client_example.py` | أمثلة على الاستخدام |
| `requirements.txt` | المكتبات المطلوبة |
| `Dockerfile` | حاوية Docker |

---

## المراجع السريعة

- 📖 [FastAPI Documentation](https://fastapi.tiangolo.com/)
- 🎤 [Faster Whisper](https://github.com/guillaumekln/faster-whisper)
- 🔊 [Bark TTS](https://github.com/suno-ai/bark)
- 💬 [Rasa Framework](https://rasa.com/)

---

## الدعم

للمساعدة والدعم:
- 📧 البريد الإلكتروني: support@voicestudio.local
- 🐛 البلاغ عن الأخطاء: GitHub Issues
- 💬 المنتدى: Community Forum

---

## الترخيص

MIT License - استخدام حر للأغراض التجارية والشخصية

---

**نسخة**: 1.0.0  
**آخر تحديث**: 2024  
**الحالة**: ✅ جاهز للإنتاج
