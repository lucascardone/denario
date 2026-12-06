# google_mlkit_text_recognition references the Chinese/Devanagari/Japanese/Korean
# recognizers as compileOnly; we only use Latin, so let R8 ignore them.
-dontwarn com.google.mlkit.vision.text.chinese.**
-dontwarn com.google.mlkit.vision.text.devanagari.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**
