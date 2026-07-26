import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Chave de assinatura do release. Mesma chave sempre, senao o Android recusa a
// atualizacao do app ja instalado e o banco de tarefas se perderia.
val keyPropertiesFile = rootProject.file("key.properties")
val keyProperties = Properties().apply {
    if (keyPropertiesFile.exists()) keyPropertiesFile.inputStream().use { load(it) }
}
val hasReleaseKey = keyProperties.getProperty("storeFile")
    ?.let { rootProject.file(it).exists() } == true

android {
    namespace = "br.com.marcelo.apptarefas"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "br.com.marcelo.apptarefas"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseKey) {
            create("release") {
                keyAlias = keyProperties.getProperty("keyAlias")
                keyPassword = keyProperties.getProperty("keyPassword")
                storeFile = rootProject.file(keyProperties.getProperty("storeFile"))
                storePassword = keyProperties.getProperty("storePassword")
            }
        }
    }

    buildTypes {
        release {
            // Sem a chave de release o build ainda sai, assinado em debug, para
            // dar para experimentar o app. Mas so a chave de release deixa
            // atualizar por cima sem perder o banco: o Android exige que a
            // assinatura da atualizacao seja a mesma da versao instalada, e a
            // chave de debug e gerada de novo em cada maquina e em cada run de
            // CI. Veja keystore/README.md.
            signingConfig = if (hasReleaseKey) {
                signingConfigs.getByName("release")
            } else {
                logger.warn(
                    "AVISO: key.properties/keystore ausentes. O APK sai assinado " +
                        "em debug e NAO servira para atualizar uma instalacao anterior.",
                )
                signingConfigs.getByName("debug")
            }
            // Sem minify: o app e pequeno e ofuscar so atrapalharia a leitura de
            // um stack trace se algo quebrar no celular. O AGP 9 liga a limpeza
            // de recursos por padrao, e ela exige o minify ligado, entao as duas
            // tem que ser desligadas juntas.
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
