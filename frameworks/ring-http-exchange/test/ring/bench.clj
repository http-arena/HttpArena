(ns ring.bench
  "Benchmark suite for bench-harness: isolates the hot paths of fortune and async-db
   routes so we can see where pangolin is slower than stock Clojure."
  (:require [jj.sql.boa :as boa]
            [ring.hikari-adapter :as hikari-adapter]
            [jsonista.core :as json]
            [clojure.string :as str]))

(set! *warn-on-reflection* true)

;; --- mock data matching production schema ---

(def ^:private mock-pg-rows
  (vec (for [i (range 50)]
         {:id i :name (str "Item-" i) :category "electronics"
          :price (+ 10 i) :quantity (* 2 i) :active true
          :tags "[\"fast\",\"eco\"]"
          :rating_score (mod i 5) :rating_count (* 10 i)})))

(def ^:private mock-fortune-rows
  [{:id 1 :message "fortune: No such file or directory"}
   {:id 2 :message "A computer scientist is someone who fixes things that aren't broken."}
   {:id 3 :message "<script>alert(\"This should not be displayed in a browser alert box.\");</script>"}
   {:id 4 :message "A bad random number generator: 1, 1, 1, 1, 1, 4.33e+67, 1, 1, 1"}
   {:id 5 :message "Any program that runs right is obsolete."}
   {:id 6 :message "Computers make very fast, very accurate mistakes."}
   {:id 7 :message "Emstrassen's theorem proved, and target reduced to: O(n^2.807)}"}
   {:id 8 :message "Feature: A bug with seniority."}
   {:id 9 :message "Flaw #1: Alarm clock rings."}
   {:id 10 :message "Profanity is the one language all programmers know best."}
   {:id 11 :message "To longest journey starts with the shortest step."}
   {:id 12 :message "フレームワークのベンチマーク"}])

(def ^:private adapter (hikari-adapter/->HikariAdapter))

;; --- transform fns copied from core (private there) ---

(defn- transform-pg-row [row]
  {:id       (:id row)
   :name     (:name row)
   :category (:category row)
   :price    (:price row)
   :quantity (:quantity row)
   :active   (:active row)
   :tags     (json/read-value (str (:tags row)))
   :rating   {:score (:rating_score row) :count (:rating_count row)}})

;; html escape for fortune rendering without majavat (broken on pangolin)
(defn- html-escape [^String s]
  (-> s
      (str/replace "&" "&amp;")
      (str/replace "<" "&lt;")
      (str/replace ">" "&gt;")
      (str/replace "\"" "&quot;")
      (str/replace "'" "&#39;")))

(defn- render-fortunes-manual [fortunes]
  (let [sb (StringBuilder. 512)]
    (.append sb "<!DOCTYPE html><html><head><title>Fortunes</title></head><body><table><tr><th>id</th><th>message</th></tr>")
    (doseq [{:keys [id message]} fortunes]
      (.append sb "<tr><td>")
      (.append sb (str id))
      (.append sb "</td><td>")
      (.append sb ^String (html-escape (str message)))
      (.append sb "</td></tr>"))
    (.append sb "</table></body></html>")
    (.toString sb)))

;; --- benchmarks map ---

(def benchmarks
  {"fortune-sort-render"
   {:setup (fn [] mock-fortune-rows)
    :f     (fn [rows]
             (let [fortunes (sort-by :message (conj rows {:id 0 :message "Additional fortune added at request time."}))]
               (render-fortunes-manual fortunes)))}

   "fortune-sort"
   {:setup (fn [] mock-fortune-rows)
    :f     (fn [rows]
             (sort-by :message (conj rows {:id 0 :message "Additional fortune added at request time."})))}

   "fortune-render-only"
   {:setup (fn []
             (sort-by :message (conj mock-fortune-rows {:id 0 :message "Additional fortune added at request time."})))
    :f     (fn [fortunes]
             (render-fortunes-manual fortunes))}

   "pg-transform-rows"
   {:setup (fn [] mock-pg-rows)
    :f     (fn [rows] (mapv transform-pg-row rows))}

   "pg-transform-and-json"
   {:setup (fn [] mock-pg-rows)
    :f     (fn [rows]
             (let [items (mapv transform-pg-row rows)]
               (json/write-value-as-string {:items items :count (count items)})))}

   "json-serialize-items"
   {:setup (fn []
             (let [items (mapv transform-pg-row mock-pg-rows)]
               {:items items :count (count items)}))
    :f     (fn [data] (json/write-value-as-string data))}

   "keyword-access"
   {:setup (fn [] (first mock-pg-rows))
    :f     (fn [row] (:id row))}

   "map-creation"
   {:setup (fn [] nil)
    :f     (fn [_] {:id 1 :name "x" :category "y" :price 10 :quantity 5 :active true
                    :tags ["a"] :rating {:score 4 :count 100}})}

   "mapv-transform"
   {:setup (fn [] (vec (range 100)))
    :f     (fn [v] (mapv inc v))}

   "persistent-vector-conj"
   {:setup (fn [] nil)
    :f     (fn [_]
             (loop [v [] i 0]
               (if (< i 100) (recur (conj v i) (inc i)) v)))}

   "transient-vector-conj"
   {:setup (fn [] nil)
    :f     (fn [_]
             (persistent!
               (loop [v (transient []) i 0]
                 (if (< i 100) (recur (conj! v i) (inc i)) v))))}

   "hashmap-assoc"
   {:setup (fn [] nil)
    :f     (fn [_]
             (loop [m {} i 0]
               (if (< i 20) (recur (assoc m (keyword (str "k" i)) i) (inc i)) m)))}

   "str-concat"
   {:setup (fn [] (mapv #(str "item-" %) (range 20)))
    :f     (fn [items] (str/join "," items))}

   "boa-build-query"
   {:setup (fn [] adapter)
    :f     (fn [a] (boa/build-query a "sql/pg-query"))}

   "parse-json-tags"
   {:setup (fn [] "[\"fast\",\"eco\",\"sale\"]")
    :f     (fn [s] (json/read-value s))}

   "concurrent-fortune-render"
   {:setup (fn []
             (let [fortunes (sort-by :message (conj mock-fortune-rows {:id 0 :message "Additional fortune added at request time."}))]
               fortunes))
    :f     (fn [fortunes]
             (let [n 100
                   latch (java.util.concurrent.CountDownLatch. n)]
               (dotimes [_ n]
                 (Thread/startVirtualThread
                   (fn []
                     (try
                       (render-fortunes-manual fortunes)
                       (finally
                         (.countDown latch))))))
               (.await latch)
               n))}

   "concurrent-map-transform"
   {:setup (fn [] mock-pg-rows)
    :f     (fn [rows]
             (let [n 100
                   latch (java.util.concurrent.CountDownLatch. n)]
               (dotimes [_ n]
                 (Thread/startVirtualThread
                   (fn []
                     (try
                       (mapv transform-pg-row rows)
                       (finally
                         (.countDown latch))))))
               (.await latch)
               n))}

   "var-invoke-overhead"
   {:setup (fn [] (first mock-pg-rows))
    :f     (fn [row]
             (let [id-val (:id row)
                   name-val (:name row)
                   cat-val (:category row)
                   price-val (:price row)]
               (str id-val "-" name-val "-" cat-val "-" price-val)))}})
