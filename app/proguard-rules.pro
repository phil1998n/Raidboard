# Bibliotheken bringen ihre Regeln selbst mit.
-keepattributes SourceFile,LineNumberTable
-renamesourcefileattribute SourceFile

# JSch lädt seine Verfahren über Klassennamen. Die Teile für Kerberos, Bouncy Castle und Agenten nutzt Raidboard nicht.
-keep class com.jcraft.jsch.** { *; }
-dontwarn com.jcraft.jsch.**
-dontwarn org.slf4j.**
