(ns ring.core-test
  (:require [clojure.test :refer [deftest is testing use-fixtures]]
            [pg-embedded-clj.core :as pg]
            [ring.hikari-adapter :as hikari-adapter]
            [jj.sql.boa :as boa]
            [jj.sql.boa.query :as boa-query]
            [jsonista.core :as json])
  (:import (com.zaxxer.hikari HikariConfig HikariDataSource)))

(def ^:dynamic *ds* nil)
(def ^:private pg-port 15433)

(def ^:private adapter (hikari-adapter/->HikariAdapter))
(def ^:private pg-query (boa/build-query adapter "sql/pg-query"))
(def ^:private crud-list-query (boa/build-query adapter "sql/crud-list"))
(def ^:private crud-read-query (boa/build-query adapter "sql/crud-read"))
(def ^:private crud-create-query (boa/build-query adapter "sql/crud-create"))
(def ^:private crud-update-query (boa/build-query adapter "sql/crud-update"))
(def ^:private fortunes-query (boa/build-query adapter "sql/fortunes"))

(defn- create-ds ^HikariDataSource []
  (let [config (doto (HikariConfig.)
                 (.setJdbcUrl (str "jdbc:postgresql://localhost:" pg-port "/postgres"))
                 (.setUsername "postgres")
                 (.setPassword "postgres")
                 (.setMaximumPoolSize 4)
                 (.setMinimumIdle 4))]
    (HikariDataSource. config)))

(defn- seed-db [^HikariDataSource ds]
  (with-open [conn (.getConnection ds)
              stmt (.createStatement conn)]
    (.execute stmt (str "CREATE TABLE IF NOT EXISTS items ("
                        "id INTEGER PRIMARY KEY, "
                        "name TEXT NOT NULL, "
                        "category TEXT NOT NULL, "
                        "price INTEGER NOT NULL, "
                        "quantity INTEGER NOT NULL, "
                        "active BOOLEAN NOT NULL, "
                        "tags JSONB NOT NULL, "
                        "rating_score INTEGER NOT NULL, "
                        "rating_count INTEGER NOT NULL)"))
    (.execute stmt (str "CREATE TABLE IF NOT EXISTS fortune ("
                        "id INTEGER PRIMARY KEY, "
                        "message TEXT NOT NULL)"))
    (.execute stmt "DELETE FROM items")
    (.execute stmt "DELETE FROM fortune")
    (.execute stmt (str "INSERT INTO items VALUES "
                        "(1, 'Widget', 'electronics', 15, 10, true, '[\"fast\"]', 4, 100), "
                        "(2, 'Gadget', 'electronics', 25, 5, true, '[\"eco\"]', 3, 50), "
                        "(3, 'Gizmo', 'books', 8, 20, true, '[\"sale\"]', 5, 200), "
                        "(4, 'Thingamajig', 'electronics', 55, 2, false, '[\"premium\"]', 2, 10), "
                        "(5, 'Doohickey', 'toys', 3, 100, true, '[\"new\"]', 1, 500)"))
    (.execute stmt (str "INSERT INTO fortune VALUES "
                        "(1, 'fortune: No such file or directory'), "
                        "(2, 'A computer scientist is someone who fixes things that aren''t broken.'), "
                        "(3, '<script>alert(\"xss\")</script>')"))))

(defn pg-fixture [f]
  (pg/with-pg {:port pg-port}
    (let [ds (create-ds)]
      (try
        (seed-db ds)
        (binding [*ds* ds]
          (f))
        (finally
          (.close ds))))))

(use-fixtures :once pg-fixture)

;; --- pg-query (async-db route) ---

(deftest pg-query-returns-matching-rows
  (let [rows (pg-query *ds* {:min 10.0 :max 30.0 :limit 50})]
    (is (= 2 (count rows)))
    (is (every? #(<= 10 (:price %) 30) rows))
    (is (= #{"Widget" "Gadget"} (set (map :name rows))))))

(deftest pg-query-respects-limit
  (let [rows (pg-query *ds* {:min 1.0 :max 100.0 :limit 2})]
    (is (= 2 (count rows)))))

(deftest pg-query-empty-range
  (let [rows (pg-query *ds* {:min 999.0 :max 1000.0 :limit 50})]
    (is (= 0 (count rows)))))

;; --- fortunes ---

(deftest fortunes-query-returns-all
  (let [rows (fortunes-query *ds*)]
    (is (= 3 (count rows)))
    (is (= #{1 2 3} (set (map :id rows))))
    (is (some #(= "<script>alert(\"xss\")</script>" (:message %)) rows))))

;; --- crud-list ---

(deftest crud-list-filters-by-category
  (let [rows (crud-list-query *ds* {:category "electronics" :limit 10 :offset 0})]
    (is (= 3 (count rows)))
    (is (every? #(= "electronics" (:category %)) rows))))

(deftest crud-list-pagination
  (let [page1 (crud-list-query *ds* {:category "electronics" :limit 2 :offset 0})
        page2 (crud-list-query *ds* {:category "electronics" :limit 2 :offset 2})]
    (is (= 2 (count page1)))
    (is (= 1 (count page2)))
    (is (empty? (clojure.set/intersection (set (map :id page1)) (set (map :id page2)))))))

(deftest crud-list-empty-category
  (let [rows (crud-list-query *ds* {:category "nonexistent" :limit 10 :offset 0})]
    (is (= 0 (count rows)))))

;; --- crud-read ---

(deftest crud-read-existing-item
  (let [rows (crud-read-query *ds* {:id 1})]
    (is (= 1 (count rows)))
    (is (= "Widget" (:name (first rows))))
    (is (= 15 (:price (first rows))))))

(deftest crud-read-nonexistent-item
  (let [rows (crud-read-query *ds* {:id 999})]
    (is (= 0 (count rows)))))

;; --- crud-create (upsert) ---

(deftest crud-create-inserts-new-item
  (let [rows (crud-create-query *ds* {:id 100 :name "TestItem" :category "test" :price 42 :quantity 7})]
    (is (= 1 (count rows)))
    (is (= 100 (:id (first rows))))
    (let [read-back (crud-read-query *ds* {:id 100})]
      (is (= "TestItem" (:name (first read-back))))
      (is (= 42 (:price (first read-back)))))))

(deftest crud-create-upsert-on-conflict
  (crud-create-query *ds* {:id 200 :name "Original" :category "test" :price 10 :quantity 1})
  (let [rows (crud-create-query *ds* {:id 200 :name "Updated" :category "test" :price 20 :quantity 2})]
    (is (= 200 (:id (first rows))))
    (let [read-back (crud-read-query *ds* {:id 200})]
      (is (= "Updated" (:name (first read-back))))
      (is (= 20 (:price (first read-back))))
      (is (= 2 (:quantity (first read-back)))))))

;; --- crud-update ---

(deftest crud-update-existing-item
  (crud-create-query *ds* {:id 300 :name "Before" :category "test" :price 10 :quantity 1})
  (let [rows (crud-update-query *ds* {:name "After" :price 99 :quantity 50 :id 300})]
    (is (= 1 (count rows)))
    (is (= 300 (:id (first rows))))
    (let [read-back (crud-read-query *ds* {:id 300})]
      (is (= "After" (:name (first read-back))))
      (is (= 99 (:price (first read-back)))))))

(deftest crud-update-nonexistent-returns-empty
  (let [rows (crud-update-query *ds* {:name "X" :price 1 :quantity 1 :id 999})]
    (is (= 0 (count rows)))))

;; --- adapter basics ---

(deftest adapter-parameterless-query
  (let [rows (boa-query/parameterless-query adapter *ds* "SELECT id, message FROM fortune ORDER BY id")]
    (is (= 3 (count rows)))
    (is (= 1 (:id (first rows))))))

(deftest adapter-parameterized-query
  (let [rows (boa-query/query adapter *ds* "SELECT id, name FROM items WHERE id = ?" [2])]
    (is (= 1 (count rows)))
    (is (= "Gadget" (:name (first rows))))))

(deftest adapter-empty-result
  (let [rows (boa-query/query adapter *ds* "SELECT * FROM items WHERE id = ?" [9999])]
    (is (= [] rows))))
