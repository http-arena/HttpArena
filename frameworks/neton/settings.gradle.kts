pluginManagement {
    repositories {
        gradlePluginPortal()
        mavenCentral()
    }
}

dependencyResolutionManagement {
    repositories {
        mavenCentral()
    }
}

rootProject.name = "neton-httparena"

includeBuild("../http")
includeBuild("../neton") {
    dependencySubstitution {
        listOf("core", "logging", "http", "routing", "database").forEach {
            substitute(module("com.netonstream:neton-$it")).using(project(":neton-$it"))
        }
    }
}
