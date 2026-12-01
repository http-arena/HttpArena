(ns ring.hikari-adapter
  (:require [jj.sql.boa.protocol.query-builder :as query-builder]
            [jj.sql.boa.query :as boa-query]
            [jj.sql.boa.strategy.jdbc :as jdbc-strategy])
  (:import (java.sql Connection PreparedStatement ResultSet ResultSetMetaData)))

(set! *warn-on-reflection* true)

(defn- set-params [^PreparedStatement stmt params]
  (let [n (count params)]
    (loop [i (int 0)]
      (when (< i n)
        (.setObject stmt (unchecked-inc-int i) (nth params i))
        (recur (unchecked-inc-int i))))))

(defn- resultset->maps [^ResultSet rs]
  (let [^ResultSetMetaData meta (.getMetaData rs)
        col-count (.getColumnCount meta)
        col-names (loop [i (int 1) acc (transient [])]
                    (if (<= i col-count)
                      (recur (unchecked-inc-int i)
                             (conj! acc (keyword (.toLowerCase (.getColumnLabel meta (int i))))))
                      (persistent! acc)))]
    (loop [result (transient [])]
      (if (.next rs)
        (recur (conj! result
                      (loop [i (int 0) m (transient {})]
                        (if (< i col-count)
                          (recur (unchecked-inc-int i)
                                 (assoc! m (nth col-names i) (.getObject rs (unchecked-inc-int i))))
                          (persistent! m)))))
        (persistent! result)))))

(def ^:private strategy (jdbc-strategy/->JDBCStrategy))

(defrecord HikariAdapter []
  boa-query/BoaQuery
  (parameterless-query [_ ds sql]
    (with-open [^Connection conn (.getConnection ^javax.sql.DataSource ds)
                ^PreparedStatement stmt (.prepareStatement conn ^String sql)
                ^ResultSet rs (.executeQuery stmt)]
      (resultset->maps rs)))
  (query [_ ds sql params]
    (with-open [^Connection conn (.getConnection ^javax.sql.DataSource ds)
                ^PreparedStatement stmt (doto (.prepareStatement conn ^String sql)
                                          (set-params params))
                ^ResultSet rs (.executeQuery stmt)]
      (resultset->maps rs)))
  query-builder/QueryBuilder
  (build-query [_ tokens]
    (query-builder/build-query strategy tokens)))

(defn ->HikariAdapter [] (HikariAdapter.))
