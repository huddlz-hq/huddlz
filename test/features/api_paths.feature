@async @conn @database @api_paths
Feature: JSON:API resource addresses
  Scenario: A client requests a group using an encoded identifier
    When I request a group with an encoded identifier through JSON:API
    Then JSON:API tells me the address was not found
