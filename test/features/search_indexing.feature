@async @database @conn @search_indexing
Feature: Control search engine indexing
  Scenario: Crawlers exclude account access pages regardless of the return destination
    Given a public group with a published huddl for sitemap discovery
    When a crawler visits account access pages with and without a return destination
    Then each account access response asks search engines not to index it
    And public discovery, group and huddl pages still allow indexing

  Scenario: Crawlers exclude empty filtered huddlz discovery pages while keeping populated searches indexable
    Given a public group with a published huddl for sitemap discovery
    When a crawler visits a filtered huddlz discovery page with no matches
    Then the empty discovery response asks search engines not to index it
    And matching filtered huddlz discovery and unfiltered discovery still allow indexing

  Scenario: Crawlers exclude empty filtered groups discovery pages while keeping populated groups indexable
    Given a public group with a published huddl for sitemap discovery
    When a crawler visits a filtered groups discovery page with no matches
    Then the empty discovery response asks search engines not to index it
    And matching filtered groups discovery and unfiltered groups discovery still allow indexing

  Scenario: Ordinary unfiltered discovery remains indexable even when empty
    When a crawler visits unfiltered huddlz and groups discovery with no public listings
    Then each unfiltered discovery response still allows indexing
