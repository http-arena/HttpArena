(ns ring.proto-check
  "Diagnostic: check protocol dispatch for majavat Builder and boa-sql Resolver.")

(defn check-protocol [proto-var-sym record-ctor-fn label]
  (println (str "--- " label " ---"))
  (try
    (let [pvar (resolve proto-var-sym)
          proto @pvar
          iface (:on-interface proto)
          obj (record-ctor-fn)]
      (println ":on-interface class:" iface)
      (println ":on-interface loader:" (some-> iface .getClassLoader))
      (println "object class:" (class obj))
      (println "object loader:" (some-> (class obj) .getClassLoader))
      (println "object supers:" (loop [c (class obj) r []] (if c (recur (.getSuperclass c) (conj r (.getName c))) r)))
      (println "object interfaces:" (vec (.getInterfaces (class obj))))
      (println "iface names:" (mapv #(.getName %) (.getInterfaces (class obj))))
      (println "instance? check:" (instance? iface obj))
      (let [obj-ifaces (.getInterfaces (class obj))
            match (first (filter #(= (.getName %) (.getName ^Class iface)) obj-ifaces))]
        (println "matching iface found?:" (some? match))
        (when match
          (println "identical? class objects:" (identical? iface match))
          (when-not (identical? iface match)
            (println "!! CLASS IDENTITY MISMATCH !!")
            (println "  proto iface loader:" (.getClassLoader ^Class iface))
            (println "  record iface loader:" (.getClassLoader ^Class match))
            (println "  proto iface hash:" (System/identityHashCode iface))
            (println "  record iface hash:" (System/identityHashCode match)))))
      (println ":impls keys:" (keys (:impls proto)))
      (println "implFor:" (clojure.lang.Protocols/implFor proto (class obj)))
      (println "declared methods:" (mapv #(.getName %) (.getDeclaredMethods (class obj)))))
    (catch Throwable t
      (println "ERROR:" (.getMessage t))
      (.printStackTrace t)))
  (println))

(defn -main []
  (println "=== Protocol dispatch diagnostic ===")
  (println)

  (require 'jj.majavat.protocol.builder)
  (require 'jj.majavat.builder)
  (check-protocol
    'jj.majavat.protocol.builder/Builder
    (fn [] (let [ctor (resolve 'jj.majavat.builder/->CachedBuilder)]
             (ctor {} {})))
    "majavat Builder / CachedBuilder")

  (require 'jj.sql.boa.protocol.resolver)
  (require 'jj.sql.boa.resource-resolver)
  (check-protocol
    'jj.sql.boa.protocol.resolver/Resolver
    (fn [] (let [ctor (resolve 'jj.sql.boa.resource-resolver/->ResourceResolver)]
             (ctor)))
    "boa-sql Resolver / ResourceResolver")

  ;; Actually CALL the protocol methods
  (println "--- Actual protocol method calls ---")
  (try
    (let [can-open? (resolve 'jj.sql.boa.protocol.resolver/can-open?)
          rr ((resolve 'jj.sql.boa.resource-resolver/->ResourceResolver))]
      (println "calling can-open? directly...")
      (println "result:" (can-open? rr "sql/pg-query")))
    (catch Throwable t
      (println "can-open? FAILED:" (.getMessage t))
      (.printStackTrace t)))

  (try
    (require 'jj.sql.boa)
    (require 'ring.hikari-adapter)
    (let [build-query (resolve 'jj.sql.boa/build-query)
          adapter ((resolve 'ring.hikari-adapter/->HikariAdapter))]
      (println "calling boa/build-query...")
      (let [qfn (build-query adapter "sql/pg-query")]
        (println "result:" qfn)))
    (catch Throwable t
      (println "build-query FAILED:" (.getMessage t))
      (.printStackTrace t)))

  (println)
  (println "=== done ==="))
