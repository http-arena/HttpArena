(defproject ring "0.1.0"

  :description ""
  :url "https://github.com/ruroru/ring-http-exchange"
  :license {:name "EPL-2.0"
            :url  "https://www.eclipse.org/legal/epl-2.0/"}

  :dependencies [[org.clojars.jj/project-pangolin "0.1.0-SNAPSHOT"]
                 [org.clojure/spec.alpha "0.5.238"]
                 [org.clojars.jj/ring-http-exchange "1.4.5"]
                 [org.clojars.jj/tassu "1.0.4"]
                 [org.clojars.jj/boa-sql "1.0.12" :exclusions [org.clojars.jj/next-jdbc-adapter]]
                 [org.clojars.jj/jdbc-strategy "1.0.12"]
                 [com.zaxxer/HikariCP "6.2.1"]
                 [org.postgresql/postgresql "42.7.14"]
                 [metosin/jsonista "1.0.0"]
                 [org.clojars.jj/majavat "2.5.6"]
                 [io.github.robaho/httpserver "1.0.29"]
]

  :exclusions [org.clojure/clojure]

  :profiles {:test {:dependencies [[org.clojars.bigsy/pg-embedded-clj "1.0.3"]
                                    [org.clojars.jj/bench-harness "0.1.0-SNAPSHOT"]]}}

  :main ^:skip-aot ring.core

  :source-paths ["src"]
  :test-paths ["test"]
  :aot :all
  :jvm-opts ["--enable-preview" "--add-modules" "jdk.incubator.vector"
             "-Dclojure.compiler.direct-linking=true"]
  :resource-paths ["resources"]

  )
